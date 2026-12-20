import AppKit
import Darwin

/// La mémoire du Mac est saturée : l'encoche nomme l'app qui en prend le plus, avec un
/// bouton pour la quitter.
@MainActor
final class LoadMonitor {
    var alerts: AlertCenter?
    var isEnabled: () -> Bool = { true }

    /// Une même app n'est pas signalée deux fois dans la demi-heure.
    private static let quietPeriod: TimeInterval = 30 * 60

    private var memorySource: DispatchSourceMemoryPressure?
    /// Dernière alerte par app (identifiant ou nom), et apps ignorées jusqu'à la fin de la session.
    private var alerted: [String: Date] = [:]
    private var ignored: Set<String> = []
    private let ownPID = getpid()

    func start() {
        guard memorySource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.memoryCritical() }
        }
        source.resume()
        memorySource = source
    }

    // MARK: - Mémoire

    /// macOS signale une mémoire saturée : on nomme l'app qui en prend le plus.
    private func memoryCritical() {
        guard let (pid, bytes) = largestApp() else { return }
        let owner = Owner(pid: pid)
        guard shouldAlert(owner.key) else { return }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
        post(owner, title: String(localized: "Mémoire saturée"), body: String(localized: "\(owner.name) en occupe \(size)"))
    }

    private func largestApp() -> (pid_t, UInt64)? {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID }
            .compactMap { app in Self.taskInfo(of: app.processIdentifier).map { (app.processIdentifier, $0.pti_resident_size) } }
            .max { $0.1 < $1.1 }
    }

    // MARK: - Alerte

    /// L'app à qui appartient le processus (Chrome pour « Google Chrome Helper »), sinon le processus.
    ///
    /// Seulement si son exécutable est dans le paquet de l'app : une commande lancée dans un
    /// terminal reste un processus à part (« Quitter » fermerait sinon tout le Terminal).
    private struct Owner {
        let key: String
        let name: String
        let pid: pid_t
        let app: NSRunningApplication?

        @MainActor
        init(pid: pid_t) {
            self.pid = pid
            let candidate = ProcessOwner.app(of: pid)
            if let candidate, let bundle = candidate.bundleURL?.path,
                LoadMonitor.executablePath(pid)?.hasPrefix(bundle + "/") == true
            {
                app = candidate
            } else {
                app = nil
            }
            name = app?.localizedName ?? LoadMonitor.processName(pid) ?? String(localized: "Un processus")
            key = app?.bundleIdentifier ?? name
        }
    }

    private func shouldAlert(_ key: String) -> Bool {
        guard isEnabled(), !ignored.contains(key) else { return false }
        if let last = alerted[key], Date().timeIntervalSince(last) < Self.quietPeriod { return false }
        alerted[key] = Date()
        return true
    }

    private func post(_ owner: Owner, title: String, body: String) {
        let icon: NotchAlert.Icon = owner.app?.bundleIdentifier.map { .app(bundleID: $0) } ?? .symbol("memorychip", .orange)
        var buttons: [NotchAlert.Button] = []
        if let app = owner.app {
            buttons.append(.init(label: String(localized: "Quitter"), role: .destructive) { app.terminate() })
        } else {
            let pid = owner.pid
            buttons.append(.init(label: String(localized: "Arrêter"), role: .destructive) { kill(pid, SIGTERM) })
        }
        buttons.append(.init(label: String(localized: "Ignorer"), role: .normal) { [weak self] in self?.ignored.insert(owner.key) })
        let alert = NotchAlert(
            icon: icon, source: String(localized: "Charge du Mac"), title: title, body: body,
            action: .run { Self.openActivityMonitor() }, buttons: buttons)
        alerts?.post(alert)
    }

    private static func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    // MARK: - libproc

    private static func taskInfo(of pid: pid_t) -> proc_taskinfo? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size ? info : nil
    }

    fileprivate static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(length), as: UTF8.self)
    }

    fileprivate static func processName(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = Int(proc_name(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(length), as: UTF8.self)
    }
}
