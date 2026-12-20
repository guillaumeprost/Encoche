import Foundation
import Observation

/// Notifications de Claude Code sur ton téléphone (ntfy), et réponses aux demandes d'autorisation.
///
/// Répondre à distance n'est possible que sur un sujet protégé : Encoche vérifie qu'on ne peut pas
/// le lire sans jeton. Chaque bouton porte un code aléatoire valable une seule fois, et « Autoriser »
/// n'est proposé que pour des actions peu risquées (voir `canAllow`) et montrées en entier.
///
/// Les boutons ne contiennent jamais le jeton principal, qui lit les sujets : au besoin, ils portent un
/// jeton de réponse, qui ne peut qu'écrire.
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
            case .unknown: String(localized: "Pas encore vérifié")
            case .protected: String(localized: "Sujet protégé : tu peux répondre depuis le téléphone")
            case .open: String(localized: "Sujet lisible par tous : réponses à distance désactivées")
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

    enum TokenKind: CaseIterable {
        /// Publie les demandes et lit les réponses : reste sur ce Mac.
        case main
        /// Envoyé dans les boutons : écriture seule sur le sujet de réponse.
        case reply

        var service: String {
            switch self {
            case .main: "com.guillaumeprost.notch.ntfy-token"
            case .reply: "com.guillaumeprost.notch.ntfy-reply-token"
            }
        }
    }

    /// Une vérification de la protection vaut une heure.
    private static let verificationLifetime: TimeInterval = 3600

    private(set) var protection: Protection = .unknown
    private(set) var hasToken = false
    private(set) var hasReplyToken = false
    /// Tu n'es pas devant le Mac (tenu à jour par `ClaudeAway`).
    @ObservationIgnored var isAway = false

    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    /// Réglages, remplacés dans les tests.
    @ObservationIgnored var configuration: @MainActor () -> Configuration
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var replyToken: String?
    @ObservationIgnored private var verified: (key: String, date: Date)?
    /// Codes envoyés au téléphone, en attente de réponse.
    @ObservationIgnored private var pending: [String: Pending] = [:]
    @ObservationIgnored private var sentPermissions: Set<UUID> = []
    @ObservationIgnored private var listener: Task<Void, Never>?
    /// Change à chaque `revoke` : une vérification commencée avant ne compte plus.
    @ObservationIgnored private var generation = 0

    init(
        claudeCode: ClaudeCodeMonitor, settings: AppSettings, session: URLSession = .init(configuration: .ephemeral),
        token: String? = nil, replyToken: String? = nil
    ) {
        self.claudeCode = claudeCode
        configuration = {
            Configuration(
                server: settings.phoneServer, topic: settings.phoneTopic, notifies: settings.phoneNotifications,
                approves: settings.phoneApprovals)
        }
        self.session = session
        store(token, as: .main)
        store(replyToken, as: .reply)
    }

    // MARK: - Jeton

    func loadTokens() async {
        for kind in TokenKind.allCases {
            guard
                let output = await ProcessRunner.run(
                    "/usr/bin/security", ["find-generic-password", "-s", kind.service, "-a", ClickUpKeychain.account, "-w"]),
                output.status == 0
            else { continue }
            let value = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
            store(value.isEmpty ? nil : value, as: kind)
        }
    }

    /// Enregistre le jeton dans le trousseau ; un texte vide l'efface.
    func setToken(_ text: String, as kind: TokenKind = .main) async {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        revoke()
        if value.isEmpty {
            store(nil, as: kind)
            _ = await ProcessRunner.run(
                "/usr/bin/security", ["delete-generic-password", "-s", kind.service, "-a", ClickUpKeychain.account])
        } else {
            guard let command = ClickUpKeychain.addCommand(value, service: kind.service),
                await ProcessRunner.run("/usr/bin/security", ["-i"], input: Data(command.utf8))?.status == 0
            else {
                protection = .failed(String(localized: "Le jeton n'a pas pu être enregistré dans le trousseau"))
                return
            }
            store(value, as: kind)
            // Une demande a pu partir avec l'ancien jeton pendant l'enregistrement.
            revoke()
        }
    }

    private func store(_ value: String?, as kind: TokenKind) {
        switch kind {
        case .main:
            token = value
            hasToken = value != nil
        case .reply:
            replyToken = value
            hasReplyToken = value != nil
        }
    }

    /// Les boutons déjà envoyés ne valent plus rien, et la protection est à revérifier : réglage ou jeton changé.
    func revoke() {
        generation += 1
        pending = [:]
        stopListening()
        protection = .unknown
        verified = nil
    }

    // MARK: - Notifications

    private var topicURL: URL? { ClaudePhonePush.url(server: configuration().server, topic: configuration().topic) }
    private var replyTopic: String { configuration().topic.trimmingCharacters(in: .whitespacesAndNewlines) + "-reponse" }
    private var replyURL: URL? { ClaudePhonePush.url(server: configuration().server, topic: replyTopic) }

    /// Le jeton ne part que chiffré (ou vers ce Mac).
    nonisolated static func isSecure(_ url: URL) -> Bool {
        url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host()))
    }

    private func request(_ url: URL, token: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        if let token, Self.isSecure(url) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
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
        var request = request(url.deletingLastPathComponent(), token: token)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        session.dataTask(with: request).resume()
    }

    // MARK: - Protection du sujet

    /// Les sujets sont-ils illisibles sans jeton, lisibles avec, et le téléphone peut-il seulement répondre ?
    @discardableResult
    func verify() async -> Protection {
        let started = generation
        let result = await checkProtection()
        guard started == generation else { return .unknown }
        protection = result
        verified = protection == .protected ? topicURL.map { ($0.absoluteString, Date()) } : nil
        return protection
    }

    private func checkProtection() async -> Protection {
        guard let topicURL, let replyURL else { return .failed(String(localized: "Sujet ou serveur invalide")) }
        guard token != nil else { return .failed(String(localized: "Ajoute un jeton d'accès ntfy")) }
        guard Self.isSecure(topicURL) else { return .failed(String(localized: "Le serveur doit être en https")) }
        for url in [topicURL, replyURL] {
            guard let anonymous = await status(url, token: nil) else { return .failed(String(localized: "Le serveur ntfy ne répond pas")) }
            if anonymous == 200 { return .open }
            guard anonymous == 401 || anonymous == 403 else {
                return .failed(String(localized: "Réponse inattendue du serveur (\(anonymous))"))
            }
            guard await status(url, token: token) == 200 else {
                return .failed(String(localized: "Le jeton n'a pas accès à « \(url.lastPathComponent) »"))
            }
            // Ce jeton part dans les notifications : il ne doit rien pouvoir lire.
            if let replyToken {
                guard let reading = await status(url, token: replyToken) else {
                    return .failed(String(localized: "Le serveur ntfy ne répond pas"))
                }
                guard reading == 401 || reading == 403 else {
                    let name = replyURL.lastPathComponent
                    return .failed(String(localized: "Le jeton de réponse doit être en écriture seule, sur « \(name) »"))
                }
            }
        }
        guard await canReply(to: replyURL) else {
            let name = replyURL.lastPathComponent
            return .failed(String(localized: "Le téléphone ne peut pas écrire sur « \(name) » : vérifie le jeton de réponse"))
        }
        return .protected
    }

    /// `GET /<sujet>/auth` : 200 si la lecture est permise.
    private func status(_ url: URL, token: String?) async -> Int? {
        let response = try? await session.data(for: request(url.appendingPathComponent("auth"), token: token)).1
        return (response as? HTTPURLResponse)?.statusCode
    }

    /// Écrit comme le fera le téléphone ; ce message n'est pas un code, il ne décide de rien.
    private func canReply(to url: URL) async -> Bool {
        var request = request(url, token: replyToken)
        request.httpMethod = "POST"
        request.httpBody = Data("verification".utf8)
        let response = try? await session.data(for: request).1
        return (response as? HTTPURLResponse)?.statusCode == 200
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
            // L'option a pu être désactivée pendant la vérification.
            remote = await isProtected() && configuration().approves
        } else {
            remote = false
        }
        // Tranchée pendant la vérification.
        guard claudeCode.permissions.contains(where: { $0 === permission }) else { return }
        let cwd = claudeCode.sessions.first { $0.id == permission.sessionID }?.cwd ?? ""
        let preview = Self.preview(permission, cwd: cwd)
        var actions: [[String: Any]] = []
        if remote, let replyURL {
            let allowed = preview.isComplete && Self.canAllow(tool: permission.toolName, input: permission.input, cwd: cwd)
            let choices: [(String, PendingPermission.Decision)] =
                (allowed ? [(String(localized: "Autoriser"), .allow)] : []) + [(String(localized: "Refuser"), .deny)]
            for (label, decision) in choices {
                let code = Self.randomCode()
                pending[code] = Pending(permission: permission, decision: decision)
                var action: [String: Any] = [
                    "action": "http", "label": label, "url": replyURL.absoluteString, "method": "POST", "body": code, "clear": true,
                ]
                if let replyToken { action["headers"] = ["Authorization": "Bearer \(replyToken)"] }
                actions.append(action)
            }
            listen()
        }
        push(
            title: String(localized: "\(permission.projectName) demande : \(permission.toolName)"), body: preview.text, urgent: true,
            actions: actions)
    }

    /// Taille maximale du message, en octets (ntfy transforme les plus longs en pièce jointe).
    nonisolated private static let previewLimit = 3000

    /// Tout ce qu'il faut pour décider : la commande entière, ou le fichier et les lignes changées.
    /// `isComplete` est faux s'il manque quelque chose : la demande ne peut alors qu'être refusée.
    static func preview(_ permission: PendingPermission, cwd: String) -> (text: String, isComplete: Bool) {
        let input = permission.input
        var lines: [String] = []
        var isComplete = true
        if let command = input["command"] as? String {
            lines = [command]
        } else if let path = input["file_path"] as? String ?? input["notebook_path"] as? String {
            lines = [relativePath(path, to: cwd)]
            switch permission.toolName {
            case "Read": break
            case "NotebookEdit":
                let mode = input["edit_mode"] as? String ?? "replace"
                let cell = input["cell_id"] as? String ?? "?"
                lines.append(String(localized: "Cellule \(cell) : \(mode)"))
                if let source = input["new_source"] as? String {
                    lines += source.components(separatedBy: "\n").map { "+ " + $0 }
                } else {
                    isComplete = mode == "delete"
                }
            default:
                if input["replace_all"] as? Bool == true { lines.append(String(localized: "Partout dans le fichier :")) }
                if let diff = ClaudeActivity.diff(tool: permission.toolName, input: input, limit: .max) {
                    lines += diff.map { ($0.kind == .removed ? "− " : "+ ") + $0.text }
                } else if permission.toolName == "Write", input["content"] as? String == "" {
                    lines.append(String(localized: "Fichier vide"))
                } else {
                    isComplete = false
                }
            }
        } else {
            lines = [permission.summary]
            isComplete = false
        }

        let text = lines.joined(separator: "\n")
        guard text.utf8.count > previewLimit else { return (text, isComplete) }
        var short = ""
        var size = 0
        for character in text {
            size += String(character).utf8.count
            if size > previewLimit { break }
            short.append(character)
        }
        return (short + "\n… " + String(localized: "Trop long pour être autorisé d'ici."), false)
    }

    /// « Sources/a.swift » dans le projet, le chemin complet ailleurs.
    nonisolated private static func relativePath(_ path: String, to cwd: String) -> String {
        let root = cwd.hasSuffix("/") ? cwd : cwd + "/"
        return root.count > 1 && path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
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
        guard configuration().approves, configuration().notifies else { return revoke() }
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
        var request = request(url, token: token)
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
    /// Ce que `xcodebuild` peut faire à distance : ni archive, ni export, ni installation, ni réglage modifié.
    nonisolated private static let xcodeActions: Set<String> = [
        "build", "test", "clean", "analyze", "build-for-testing", "test-without-building", "-quiet", "-list", "-version",
    ]
    nonisolated private static let xcodeOptions: Set<String> = [
        "-project", "-workspace", "-scheme", "-target", "-configuration", "-destination", "-sdk", "-arch", "-testPlan",
    ]

    /// `true` pour une lecture ou une modification dans le dossier du projet, ou une commande connue,
    /// seule et sans redirection. Tout le reste ne peut qu'être refusé depuis le téléphone.
    nonisolated static func canAllow(
        tool: String, input: [String: Any], cwd: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        switch tool {
        case "Bash":
            return (input["command"] as? String).map(canAllow(command:)) ?? false
        case "Read", "Edit", "MultiEdit", "Write", "NotebookEdit":
            guard let path = input["file_path"] as? String ?? input["notebook_path"] as? String,
                let root = realComponents(cwd), let file = realComponents(path), let home = realComponents(home)
            else { return false }
            // Ton dossier personnel (ou au-dessus) n'est pas un projet : il contient ~/Library/LaunchAgents.
            guard root.count > 1, !home.starts(with: root) else { return false }
            guard file.count > root.count, file.starts(with: root) else { return false }
            // Fichiers cachés (.env, .git, .claude…) : secrets ou réglages.
            return !file.dropFirst(root.count).contains { $0.hasPrefix(".") }
        default: return false
        }
    }

    nonisolated private static func canAllow(command: String) -> Bool {
        guard command.count <= 200, command.wholeMatch(of: /[A-Za-z0-9 _.\/:=@,+\-]+/) != nil,
            !command.contains("--output"), !command.contains("exec"), !command.contains("..")
        else { return false }
        // Rien hors du projet : ni chemin absolu, ni option qui en contient un.
        let values = command.split(whereSeparator: { " =:,".contains($0) })
        guard !values.contains(where: { $0.hasPrefix("/") }) else { return false }
        // Ni fichier caché (.env, .git…), comme pour les lectures.
        guard !values.contains(where: { $0.split(separator: "/").contains { $0 != "." && $0.hasPrefix(".") } }) else { return false }

        guard let known = safeCommands.first(where: { command == $0 || command.hasPrefix($0 + " ") }) else { return false }
        let arguments = command.dropFirst(known.count).split(separator: " ").map(String.init)
        switch known.split(separator: " ")[0] {
        case "git":
            return !arguments.contains { $0.hasPrefix("--no-index") || $0.hasPrefix("--ext-diff") }
        case "make":
            // Un mot de plus serait une autre cible (« make test deploy »).
            return arguments.isEmpty
        case "npm", "yarn", "pnpm", "bun":
            // Des noms de tests, pas d'options (« --publish »).
            return !arguments.contains { $0.hasPrefix("-") && $0 != "--" }
        case "xcodebuild":
            var rest = arguments[...]
            while let argument = rest.popFirst() {
                if xcodeOptions.contains(argument) {
                    guard let value = rest.popFirst(), !value.hasPrefix("-") else { return false }
                } else if !xcodeActions.contains(argument), !argument.hasPrefix("-only-testing:"), !argument.hasPrefix("-skip-testing:") {
                    return false
                }
            }
            return true
        default:
            return true
        }
    }

    /// Le chemin réel, liens symboliques suivis, même si la fin n'existe pas encore (nouveau fichier).
    /// `nil` pour un chemin relatif, avec « .. », ou qui passe par un lien cassé.
    nonisolated private static func realComponents(_ path: String) -> [String]? {
        guard path.hasPrefix("/") else { return nil }
        var existing = path.split(separator: "/").map(String.init)
        guard !existing.contains("..") else { return nil }
        var missing: [String] = []
        while true {
            let current = "/" + existing.joined(separator: "/")
            if let resolved = realpath(current, nil) {
                defer { free(resolved) }
                return ["/"] + String(cString: resolved).split(separator: "/").map(String.init) + missing
            }
            var info = stat()
            // Il existe mais ne mène nulle part : lien cassé, ou dossier illisible.
            guard lstat(current, &info) != 0, errno == ENOENT, let last = existing.popLast() else { return nil }
            missing.insert(last, at: 0)
        }
    }
}
