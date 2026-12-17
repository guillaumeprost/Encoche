import Foundation
import Observation

/// Notifications de Claude Code sur ton téléphone (ntfy), et réponses aux demandes d'autorisation.
///
/// Répondre à distance n'est possible que sur un sujet protégé : Encoche vérifie qu'on ne peut pas
/// le lire sans jeton. Chaque bouton porte un code aléatoire valable une seule fois, et « Autoriser »
/// n'est proposé que pour des actions peu risquées (voir `canAllow`).
@Observable
@MainActor
final class ClaudePhone {
    enum Protection: Equatable {
        case unknown
        case protected
        /// Lisible sans jeton : pas de réponse à distance.
        case open
        case failed(String)

        var label: String {
            switch self {
            case .unknown: "Pas encore vérifié"
            case .protected: "Sujet protégé : tu peux répondre depuis le téléphone"
            case .open: "Sujet lisible par tous : réponses à distance désactivées"
            case .failed(let reason): reason
            }
        }
    }

    struct Configuration {
        var server: String
        var topic: String
        var notifies: Bool
        var approves: Bool
    }

    private struct Pending {
        weak var permission: PendingPermission?
        let decision: PendingPermission.Decision
    }

    nonisolated static let tokenService = "com.guillaumeprost.notch.ntfy-token"
    /// Une vérification de la protection vaut une heure.
    private static let verificationLifetime: TimeInterval = 3600

    private(set) var protection: Protection = .unknown
    private(set) var hasToken = false
    /// Tu n'es pas devant le Mac (tenu à jour par `ClaudeAway`).
    @ObservationIgnored var isAway = false

    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    /// Réglages, remplacés dans les tests.
    @ObservationIgnored var configuration: @MainActor () -> Configuration
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var verified: (key: String, date: Date)?
    /// Codes envoyés au téléphone, en attente de réponse.
    @ObservationIgnored private var pending: [String: Pending] = [:]
    @ObservationIgnored private var sentPermissions: Set<UUID> = []
    @ObservationIgnored private var listener: Task<Void, Never>?

    init(claudeCode: ClaudeCodeMonitor, settings: AppSettings, session: URLSession = .init(configuration: .ephemeral), token: String? = nil)
    {
        self.claudeCode = claudeCode
        configuration = {
            Configuration(
                server: settings.phoneServer, topic: settings.phoneTopic, notifies: settings.phoneNotifications,
                approves: settings.phoneApprovals)
        }
        self.session = session
        self.token = token
        hasToken = token != nil
    }

    // MARK: - Jeton

    func loadToken() async {
        guard
            let output = await ProcessRunner.run(
                "/usr/bin/security", ["find-generic-password", "-s", Self.tokenService, "-a", ClickUpKeychain.account, "-w"]),
            output.status == 0
        else { return }
        let value = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        token = value.isEmpty ? nil : value
        hasToken = token != nil
    }

    /// Enregistre le jeton dans le trousseau ; un texte vide l'efface.
    func setToken(_ text: String) async {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        protection = .unknown
        verified = nil
        if value.isEmpty {
            _ = await ProcessRunner.run(
                "/usr/bin/security", ["delete-generic-password", "-s", Self.tokenService, "-a", ClickUpKeychain.account])
            token = nil
        } else {
            guard let command = ClickUpKeychain.addCommand(value, service: Self.tokenService),
                await ProcessRunner.run("/usr/bin/security", ["-i"], input: Data(command.utf8))?.status == 0
            else {
                protection = .failed("Le jeton n'a pas pu être enregistré dans le trousseau")
                return
            }
            token = value
        }
        hasToken = token != nil
    }

    // MARK: - Notifications

    private var topicURL: URL? { ClaudePhonePush.url(server: configuration().server, topic: configuration().topic) }
    private var replyTopic: String { configuration().topic.trimmingCharacters(in: .whitespacesAndNewlines) + "-reponse" }
    private var replyURL: URL? { ClaudePhonePush.url(server: configuration().server, topic: replyTopic) }

    /// Le jeton ne part que chiffré (ou vers ce Mac).
    nonisolated static func isSecure(_ url: URL) -> Bool {
        url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host()))
    }

    private func request(_ url: URL, authorized: Bool = true) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        if authorized, let token, Self.isSecure(url) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    func notifyIfAway(title: String, body: String, urgent: Bool = true) {
        guard isAway, configuration().notifies else { return }
        push(title: title, body: body, urgent: urgent)
    }

    /// Publie en JSON à la racine du serveur : le titre et les boutons y acceptent les accents.
    func push(title: String, body: String, urgent: Bool = false, actions: [[String: Any]] = []) {
        guard let url = topicURL else { return }
        var payload: [String: Any] = [
            "topic": url.lastPathComponent, "title": title, "message": body, "priority": urgent ? 4 : 3,
            "tags": [urgent ? "raised_hand" : "white_check_mark"],
        ]
        if !actions.isEmpty { payload["actions"] = actions }
        var request = request(url.deletingLastPathComponent())
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        session.dataTask(with: request).resume()
    }

    // MARK: - Protection du sujet

    /// Le sujet est-il illisible sans jeton, et lisible avec ?
    @discardableResult
    func verify() async -> Protection {
        protection = await checkProtection()
        verified = protection == .protected ? topicURL.map { ($0.absoluteString, Date()) } : nil
        return protection
    }

    private func checkProtection() async -> Protection {
        guard let topicURL, let replyURL else { return .failed("Sujet ou serveur invalide") }
        guard token != nil else { return .failed("Ajoute un jeton d'accès ntfy") }
        guard Self.isSecure(topicURL) else { return .failed("Le serveur doit être en https") }
        for url in [topicURL, replyURL] {
            guard let anonymous = await status(url, authorized: false) else { return .failed("Le serveur ntfy ne répond pas") }
            if anonymous == 200 { return .open }
            guard anonymous == 401 || anonymous == 403 else { return .failed("Réponse inattendue du serveur (\(anonymous))") }
            guard await status(url, authorized: true) == 200 else {
                return .failed("Le jeton n'a pas accès à « \(url.lastPathComponent) »")
            }
        }
        return .protected
    }

    /// `GET /<sujet>/auth` : 200 si la lecture est permise.
    private func status(_ url: URL, authorized: Bool) async -> Int? {
        let response = try? await session.data(for: request(url.appendingPathComponent("auth"), authorized: authorized)).1
        return (response as? HTTPURLResponse)?.statusCode
    }

    private func isProtected() async -> Bool {
        if let verified, verified.key == topicURL?.absoluteString, Date().timeIntervalSince(verified.date) < Self.verificationLifetime {
            return true
        }
        return await verify() == .protected
    }

    // MARK: - Demandes d'autorisation

    /// Envoie les nouvelles demandes au téléphone, et oublie celles qui sont tranchées.
    func permissionsChanged() {
        let current = claudeCode.permissions
        let ids = Set(current.map(\.id))
        sentPermissions.formIntersection(ids)
        pending = pending.filter { $0.value.permission.map { ids.contains($0.id) } ?? false }
        if pending.isEmpty { stopListening() }
        guard isAway, configuration().notifies else { return }
        for permission in current where sentPermissions.insert(permission.id).inserted {
            Task { await send(permission) }
        }
    }

    func send(_ permission: PendingPermission) async {
        let remote: Bool
        if configuration().approves, permission.toolName != "AskUserQuestion", !permission.isPlan {
            remote = await isProtected()
        } else {
            remote = false
        }
        // Tranchée pendant la vérification.
        guard claudeCode.permissions.contains(where: { $0 === permission }) else { return }
        let cwd = claudeCode.sessions.first { $0.id == permission.sessionID }?.cwd ?? ""
        var actions: [[String: Any]] = []
        if remote, let replyURL {
            let allowed = Self.canAllow(tool: permission.toolName, input: permission.input, cwd: cwd)
            let choices: [(String, PendingPermission.Decision)] = (allowed ? [("Autoriser", .allow)] : []) + [("Refuser", .deny)]
            for (label, decision) in choices {
                let code = Self.randomCode()
                pending[code] = Pending(permission: permission, decision: decision)
                var action: [String: Any] = [
                    "action": "http", "label": label, "url": replyURL.absoluteString, "method": "POST", "body": code, "clear": true,
                ]
                if let token { action["headers"] = ["Authorization": "Bearer \(token)"] }
                actions.append(action)
            }
            listen()
        }
        push(
            title: "\(permission.projectName) demande : \(permission.toolName)", body: Self.details(permission), urgent: true,
            actions: actions)
    }

    /// Tout ce qu'il faut pour décider : la commande entière, ou les lignes changées.
    static func details(_ permission: PendingPermission) -> String {
        var lines = [(permission.input["command"] as? String).map { String($0.prefix(600)) } ?? permission.summary]
        if let diff = permission.diff {
            lines += diff.map { line in
                switch line.kind {
                case .added: "+ " + line.text
                case .removed: "− " + line.text
                case .more: line.text
                }
            }
        }
        return String(lines.joined(separator: "\n").prefix(1500))
    }

    /// Code de 128 bits tiré au hasard, valable une fois.
    nonisolated static func randomCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<2).map { _ in
            let hex = String(generator.next(), radix: 16)
            return String(repeating: "0", count: 16 - hex.count) + hex
        }.joined()
    }

    /// Réponse reçue : elle n'agit que si son code est encore attendu.
    func receive(_ line: String) {
        guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
            event["event"] as? String == "message", let code = event["message"] as? String,
            let entry = pending.removeValue(forKey: code), let permission = entry.permission,
            claudeCode.permissions.contains(where: { $0 === permission })
        else { return }
        // L'autre bouton de la même demande ne vaut plus rien.
        pending = pending.filter { $0.value.permission !== permission }
        claudeCode.decide(permission, entry.decision)
        if pending.isEmpty { stopListening() }
    }

    private func listen() {
        guard listener == nil, let replyURL,
            let url = URL(string: replyURL.absoluteString + "/json?since=10m")
        else { return }
        var request = request(url)
        // Le serveur envoie un signe de vie toutes les 45 s environ.
        request.timeoutInterval = 120
        let session = session
        listener = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let (bytes, _) = try await session.bytes(for: request)
                    for try await line in bytes.lines { self?.receive(line) }
                } catch {
                    NSLog("[Encoche] ntfy replies: %@", error.localizedDescription)
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Actions peu risquées

    /// Début des commandes que tu peux autoriser à distance : lecture de git, tests et compilation.
    nonisolated static let safeCommands = [
        "git status", "git diff", "git log", "ls", "pwd", "npm test", "npm run test", "npm run build", "npm run lint",
        "yarn test", "pnpm test", "bun test", "swift test", "swift build", "xcodebuild", "cargo test", "cargo build",
        "go test", "go build", "pytest", "make test", "./scripts/test.sh",
    ]

    /// `true` pour une lecture ou une modification dans le dossier du projet, ou une commande connue,
    /// seule et sans redirection. Tout le reste ne peut qu'être refusé depuis le téléphone.
    nonisolated static func canAllow(tool: String, input: [String: Any], cwd: String) -> Bool {
        switch tool {
        case "Bash":
            guard let command = input["command"] as? String, command.count <= 200,
                command.wholeMatch(of: /[A-Za-z0-9 _.\/:=@,+\-]+/) != nil,
                !command.contains("--output"), !command.contains("exec"), !command.contains("..")
            else { return false }
            // Rien hors du projet : ni chemin absolu, ni option qui en contient un.
            guard !command.split(whereSeparator: { " =:,".contains($0) }).contains(where: { $0.hasPrefix("/") }),
                !command.contains("--ext-diff")
            else { return false }
            return safeCommands.contains { command == $0 || command.hasPrefix($0 + " ") }
        case "Read", "Edit", "MultiEdit", "Write", "NotebookEdit":
            guard let path = input["file_path"] as? String ?? input["notebook_path"] as? String, !cwd.isEmpty else { return false }
            let root = URL(fileURLWithPath: cwd).standardizedFileURL.resolvingSymlinksInPath().pathComponents
            let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().pathComponents
            guard root.count > 1, file.count > root.count, Array(file.prefix(root.count)) == root else { return false }
            // Fichiers cachés (.env, .git, .claude…) : secrets ou réglages.
            return !file.dropFirst(root.count).contains { $0.hasPrefix(".") }
        default: return false
        }
    }
}
