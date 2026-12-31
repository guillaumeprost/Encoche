import AppKit
import CryptoKit
import Observation
import Security

/// Mises à jour depuis les Releases GitHub d'Encoche.
///
/// Une fois par jour (et à la demande), Encoche lit la dernière version publiée. Si elle est plus
/// récente, une notification propose de l'installer : le zip est téléchargé, vérifié (même app,
/// même version, signature intacte et **même certificat** que l'Encoche en cours), puis remplace
/// l'app et la relance. Un build compilé depuis le code a son propre certificat : la mise à jour
/// n'est alors que signalée (`git pull` puis `./scripts/install.sh`).
///
/// Seule l'API publique de GitHub est contactée, sans compte ni donnée personnelle.
@Observable
@MainActor
final class Updater {
    struct Release: Equatable, Sendable {
        let version: String
        let notes: String
        let page: URL
        let asset: URL?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case installing(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "updater.lastCheck") as? Date

    @ObservationIgnored var alerts: AlertCenter?
    @ObservationIgnored var isEnabled: () -> Bool = { true }
    @ObservationIgnored private var timer: Timer?
    /// Version déjà annoncée : une seule notification par version.
    @ObservationIgnored private var announced = UserDefaults.standard.string(forKey: "updater.announced")

    nonisolated static let repository = "guillaumeprost/Encoche"
    nonisolated static let checkInterval: TimeInterval = 24 * 3600

    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// La copie en cours peut être remplacée par une Release : installée dans un dossier
    /// modifiable, et signée par le même certificat que les Releases (vérifié à l'installation).
    var canInstall: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Applications/")
            && FileManager.default.isWritableFile(atPath: (path as NSString).deletingLastPathComponent)
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            self?.checkIfDue()
        }
    }

    private func checkIfDue(now: Date = Date()) {
        guard isEnabled() else { return }
        if let lastCheck, now.timeIntervalSince(lastCheck) < Self.checkInterval { return }
        check(userInitiated: false)
    }

    func check(userInitiated: Bool = true) {
        if case .installing = state { return }
        state = .checking
        Task {
            do {
                let release = try await Self.latestRelease()
                lastCheck = Date()
                UserDefaults.standard.set(lastCheck, forKey: "updater.lastCheck")
                guard Self.isNewer(release.version, than: currentVersion) else {
                    state = .upToDate
                    return
                }
                state = .available(release)
                if userInitiated || announced != release.version { announce(release) }
            } catch {
                state = userInitiated ? .failed(error.localizedDescription) : .idle
            }
        }
    }

    private func announce(_ release: Release) {
        announced = release.version
        UserDefaults.standard.set(release.version, forKey: "updater.announced")
        var alert = NotchAlert(
            icon: .symbol("arrow.down.app.fill", .blue), source: "Encoche",
            title: String(localized: "Encoche \(release.version) est disponible"),
            body: release.notes.isEmpty ? String(localized: "Tu as la version \(currentVersion).") : String(release.notes.prefix(160)),
            action: .openURL(release.page))
        alert.buttons =
            (canInstall && release.asset != nil
                ? [.init(label: String(localized: "Installer"), role: .primary) { [weak self] in self?.install(release) }] : [])
            + [.init(label: String(localized: "Voir"), role: .normal) { NSWorkspace.shared.open(release.page) }]
        alert.expires = true
        alerts?.post(alert)
    }

    // MARK: - Installation

    func install(_ release: Release) {
        guard let asset = release.asset else { return }
        if case .installing = state { return }
        state = .installing(String(localized: "Téléchargement…"))
        Task {
            do {
                let folder = try await Self.download(asset)
                state = .installing(String(localized: "Vérification…"))
                let newApp = try await Self.verifiedApp(in: folder, version: release.version)
                state = .installing(String(localized: "Redémarrage…"))
                try Self.replaceAndRelaunch(with: newApp)
            } catch {
                state = .failed(error.localizedDescription)
                alerts?.post(
                    NotchAlert(
                        icon: .symbol("exclamationmark.triangle.fill", .orange), source: "Encoche",
                        title: String(localized: "Mise à jour impossible"), body: error.localizedDescription, action: .openURL(release.page)
                    ))
            }
        }
    }

    struct UpdateError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Télécharge et décompresse le zip dans un dossier temporaire neuf.
    nonisolated static func download(_ url: URL) async throws -> URL {
        guard isTrustedDownload(url) else { throw UpdateError(message: String(localized: "Adresse de téléchargement inattendue")) }
        let (file, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError(message: String(localized: "Téléchargement refusé par GitHub"))
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Encoche-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("Encoche.zip")
        try FileManager.default.moveItem(at: file, to: zip)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        return folder
    }

    /// L'app décompressée, si c'est bien Encoche, à la bonne version, signée par le même certificat.
    nonisolated static func verifiedApp(in folder: URL, version: String) async throws -> URL {
        let app = folder.appendingPathComponent("Encoche.app")
        guard let bundle = Bundle(url: app),
            bundle.bundleIdentifier == Bundle.main.bundleIdentifier
        else { throw UpdateError(message: String(localized: "Le zip ne contient pas Encoche")) }
        guard bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw UpdateError(message: String(localized: "La version téléchargée ne correspond pas"))
        }
        do {
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        } catch {
            throw UpdateError(message: String(localized: "Signature de la nouvelle version invalide"))
        }
        guard let mine = signingCertificateHash(of: Bundle.main.bundleURL),
            let theirs = signingCertificateHash(of: app), mine == theirs
        else {
            throw UpdateError(
                message: String(
                    localized:
                        "Cette copie d'Encoche n'est pas signée comme les versions publiées (compilée depuis le code ?). Mets-la à jour avec git pull puis ./scripts/install.sh."
                ))
        }
        return app
    }

    /// Remplace l'app en cours une fois qu'elle a quitté, puis relance la nouvelle.
    private static func replaceAndRelaunch(with newApp: URL) throws {
        let destination = Bundle.main.bundlePath
        let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            /bin/rm -rf "$2.old"
            if /bin/mv "$2" "$2.old"; then
              if /usr/bin/ditto "$3" "$2"; then
                /bin/rm -rf "$2.old"
              else
                /bin/rm -rf "$2"; /bin/mv "$2.old" "$2"
              fi
            fi
            /usr/bin/open "$2"
            /bin/rm -rf "$4"
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "encoche-update", String(getpid()), destination, newApp.path,
            newApp.deletingLastPathComponent().path,
        ]
        try process.run()
        NSApp.terminate(nil)
    }

    // MARK: - GitHub

    nonisolated static func latestRelease() async throws -> Release {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw UpdateError(message: String(localized: "Adresse invalide"))
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Encoche-updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let release = parse(data) else {
            throw UpdateError(message: String(localized: "GitHub ne répond pas"))
        }
        return release
    }

    nonisolated static func parse(_ data: Data) -> Release? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let tag = json["tag_name"] as? String,
            let page = (json["html_url"] as? String).flatMap(URL.init(string:))
        else { return nil }
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assets = json["assets"] as? [[String: Any]] ?? []
        let asset = assets.first { ($0["name"] as? String) == "Encoche-\(version).zip" }
            .flatMap { $0["browser_download_url"] as? String }
            .flatMap(URL.init(string:))
        let notes =
            (json["body"] as? String ?? "")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") } ?? ""
        return Release(version: version, notes: notes, page: page, asset: asset)
    }

    /// Le zip ne vient que de GitHub, en HTTPS.
    nonisolated static func isTrustedDownload(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix("/\(repository)/releases/download/")
    }

    /// « 1.10.0 » est plus récent que « 1.9.2 ».
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int] { version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let a = parts(candidate)
        let b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - Outils

    /// Empreinte SHA-256 du certificat qui a signé l'app.
    nonisolated static func signingCertificateHash(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let dictionary = info as? [String: Any],
            let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate],
            let leaf = certificates.first
        else { return nil }
        let data = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError(message: String(localized: "\(tool) a échoué")) }
    }
}
