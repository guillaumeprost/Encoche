import AppKit
import Observation

/// État des sessions Claude Code, alimenté par les hooks.
@Observable
@MainActor
final class ClaudeCodeMonitor {
    private static let staleAfter: TimeInterval = 2 * 3600
    /// Sans nouvelle d'une session qui travaille depuis ce délai, on regarde si tu l'as interrompue.
    static let quietAfter: TimeInterval = 20
    /// Sans nouvelle depuis ce délai après une réponse écrite sans outil, la session a fini.
    static let answeredAfter: TimeInterval = 90
    /// Sessions gardées dans le sélecteur (les plus récentes).
    static let recentLimit = 5

    private(set) var sessions: [ClaudeCodeSession] = []
    private(set) var permissions: [PendingPermission] = []
    /// Derniers appels d'outils annoncés par session (PreToolUse), pour relier la demande qui suit
    /// au bon appel, même quand des agents travaillent en parallèle.
    @ObservationIgnored private var recentToolUses: [String: [ToolUse]] = [:]
    private struct ToolUse {
        let tool: String
        let id: String
        let input: String
    }
    /// Déclencheur de la compaction en cours (« manual » pour /compact, « auto »), par session.
    @ObservationIgnored private var compactTrigger: [String: String] = [:]

    /// Paramètres d'un outil sous une forme comparable.
    nonisolated static func inputKey(_ input: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    @ObservationIgnored private var answerCheck: Timer?
    /// Alerte qui attend ta réponse (« … t'attend », « … te demande »), retirée dès que la session reprend.
    @ObservationIgnored private var waitingAlerts: [String: UUID] = [:]
    private(set) var hooksInstalled = ClaudeHooksInstaller.isInstalled()
    private(set) var hooksError: String?

    private var server: HookServer?
    /// Pour signaler dans l'encoche une session qui t'attend ou qui a fini.
    var alerts: AlertCenter?
    /// Terminal choisi pour les nouvelles sessions (`nil` : celui qui est ouvert).
    @ObservationIgnored var preferredTerminal: @MainActor () -> SessionTerminal? = { nil }
    /// Affiche une session dans l'encoche (onglet Claude), branché par l'app.
    @ObservationIgnored var openInNotch: @MainActor (String) -> Void = { _ in }
    /// Activité en direct d'un autre programme (`POST /activity`), branché par l'app.
    @ObservationIgnored var onActivity: (@MainActor ([String: Any]) -> String?)?
    private var cleanupTimer: Timer?

    /// L'app de la session (terminal, app Claude) est au premier plan : pas besoin de notification.
    @ObservationIgnored var isSessionAppInFront: @MainActor (pid_t?) -> Bool = ClaudeCodeMonitor.isAppInFront
    /// Le processus Claude Code d'une session tourne encore (remplaçable dans les tests).
    @ObservationIgnored var isProcessAlive: (pid_t) -> Bool = ClaudeCodeMonitor.processExists
    @ObservationIgnored private var isCheckingSessions = false

    /// `listens: false` (tests) : ni serveur de hooks, ni minuteurs, ni lecture des transcriptions.
    init(listens: Bool = true) {
        guard listens else { return }
        let server = HookServer(
            onEvent: { [weak self] event in self?.handle(event) },
            onPermission: { [weak self] event, reply in self?.handlePermission(event, reply: reply) },
            onActivity: { [weak self] json in
                // `nil` du gestionnaire veut dire « accepté » : ne pas le confondre avec son absence.
                guard let handle = self?.onActivity else { return String(localized: "Encoche n'est pas prête") }
                return handle(json)
            }
        )
        server.start()
        self.server = server

        // Ajoute les hooks apparus depuis l'installation (ex. demandes de permission).
        if hooksInstalled {
            do {
                try ClaudeHooksInstaller.install()
            } catch {
                NSLog("[Encoche] Claude hooks update failed: \(error)")
                hooksError = error.localizedDescription
            }
        }

        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.checkSessions() }
            }
        }
        loadRecentSessions()
    }

    /// Retrouve les dernières sessions dans les transcriptions de Claude Code,
    /// pour que le sélecteur ne soit pas vide après un lancement.
    private func loadRecentSessions() {
        Task {
            let found = await ClaudeTranscript.recentSessions(limit: Self.recentLimit + 3)
            for item in found where !sessions.contains(where: { $0.id == item.id }) {
                guard let cwd = item.info.cwd, !isAskSession(cwd) else { continue }
                var session = ClaudeCodeSession(id: item.id, cwd: cwd, state: .inactive, detail: nil, updatedAt: item.date)
                session.title = item.info.title
                session.prompt = item.info.lastPrompt
                session.lastMessage = item.info.lastMessage
                session.transcriptPath = item.path
                learnContextWindow(item.info)
                session.contextTokens = item.info.contextTokens
                session.model = item.info.model
                if let tokens = item.info.contextTokens {
                    session.contextWindow = ClaudeCodeSession.contextWindow(
                        model: item.info.model, tokens: tokens, largeModels: largeContextModels)
                }
                sessions.append(session)
            }
            trimSessions()
        }
    }

    /// Session en train de travailler (la plus récente), pour l'activité en direct.
    var workingSession: ClaudeCodeSession? {
        sessions.filter { $0.state == .working }.max { $0.updatedAt < $1.updatedAt }
    }

    var waitingCount: Int { sessions.filter { $0.state == .waiting }.count }
    /// Sessions qui travaillent en même temps.
    var workingCount: Int { sessions.filter { $0.state == .working }.count }

    /// Session qui vient de finir : le personnage saute de joie quelques secondes.
    private(set) var celebratingSessionID: String?
    /// Session dont un outil vient d'échouer : le personnage s'inquiète quelques secondes.
    private(set) var worriedSessionID: String?
    @ObservationIgnored private var moodGeneration = 0
    static let moodDuration: Duration = .seconds(4)

    var isCelebrating: Bool { celebratingSessionID != nil }

    /// Humeur du personnage pour une session.
    func mood(of session: ClaudeCodeSession) -> ClaudeMascot.Mood {
        if session.id == worriedSessionID, session.state == .working { return .worried }
        switch session.state {
        case .working:
            return .working(tool: session.currentTool, compacting: session.detail == ClaudeActivity.compacting)
        case .waiting: return .waiting
        case .done: return session.id == celebratingSessionID ? .celebrating : .idle
        case .idle: return .idle
        case .inactive: return .sleeping
        }
    }

    private func setMood(celebrating: String? = nil, worried: String? = nil) {
        celebratingSessionID = celebrating
        worriedSessionID = worried
        moodGeneration += 1
        let generation = moodGeneration
        Task { [weak self] in
            try? await Task.sleep(for: Self.moodDuration)
            guard let self, self.moodGeneration == generation else { return }
            self.celebratingSessionID = nil
            self.worriedSessionID = nil
        }
    }

    /// Dossiers des dernières sessions, pour en démarrer une nouvelle au même endroit.
    var recentProjects: [String] {
        var seen: Set<String> = []
        return sortedSessions.map(\.cwd).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Démarre une session Claude Code dans ce dossier, dans un nouvel onglet de terminal.
    func startSession(in cwd: String, prompt: String) async -> ClaudeReply.Outcome {
        let terminal = SessionTerminal.pick(
            preferred: preferredTerminal(), installed: SessionTerminal.installed,
            running: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)))
        return await ClaudeReply.startCodeSession(prompt, in: cwd, cli: ClaudeAsk.defaultCLI, terminal: terminal)
    }

    /// Une session a donné signe de vie récemment (pour suivre les quotas sans interroger le service pour rien).
    var hasRecentActivity: Bool {
        sessions.contains { $0.state != .inactive && Date().timeIntervalSince($0.updatedAt) < 15 * 60 }
    }
    /// L'encoche repliée signale en continu les sessions qui t'attendent
    /// (les fins de tâche passent par une notification).
    var needsAttention: Bool { waitingCount > 0 }

    /// Plus récentes d'abord, celles qui t'attendent en tête.
    var sortedSessions: [ClaudeCodeSession] {
        sessions.sorted { a, b in
            if (a.state == .waiting) != (b.state == .waiting) { return a.state == .waiting }
            if (a.state == .inactive) != (b.state == .inactive) { return b.state == .inactive }
            return a.updatedAt > b.updatedAt
        }
    }

    func permission(for sessionID: String) -> PendingPermission? {
        permissions.first { $0.sessionID == sessionID }
    }

    // MARK: - Hooks

    func installHooks() {
        do {
            try ClaudeHooksInstaller.install()
            hooksError = nil
        } catch {
            hooksError = error.localizedDescription
        }
        hooksInstalled = ClaudeHooksInstaller.isInstalled()
    }

    func uninstallHooks() {
        do {
            try ClaudeHooksInstaller.uninstall()
            hooksError = nil
        } catch {
            hooksError = error.localizedDescription
        }
        hooksInstalled = ClaudeHooksInstaller.isInstalled()
    }

    /// Ramène au premier plan l'app où tourne la session (terminal sur le bon onglet, conversation
    /// de l'app Claude, éditeur…). Session fermée ou app introuvable : la session s'ouvre dans l'encoche.
    func focus(_ sessionID: String) {
        let session = sessions.first { $0.id == sessionID }
        guard let session, session.state != .inactive, let pid = session.pid else {
            openInNotch(sessionID)
            return
        }
        Task {
            let shown = await revealSession(pid, session.title, sessionID)
            if !shown { openInNotch(sessionID) }
        }
    }

    /// Remplaçable dans les tests (pas d'AppleScript ni de changement d'app).
    @ObservationIgnored var revealSession: @MainActor (pid_t, String?, String) async -> Bool = { pid, title, id in
        await ClaudeReply.reveal(process: pid, sessionTitle: title, cliID: id)
    }

    /// Session prête à recevoir un message. Pendant une demande d'autorisation, le texte et son Entrée
    /// valideraient le choix affiché (souvent « Oui ») : rien ne part.
    private func recipient(_ sessionID: String, asChoice: Bool = false) -> Result<(ClaudeCodeSession, pid_t), SendRefusal> {
        guard let session = sessions.first(where: { $0.id == sessionID }) else {
            return .failure(.init(reason: String(localized: "Session introuvable")))
        }
        guard session.state != .inactive, let pid = session.pid else {
            return .failure(.init(reason: String(localized: "Session fermée")))
        }
        guard asChoice || session.state != .waiting else {
            return .failure(.init(reason: String(localized: "Réponds d'abord à la demande de Claude")))
        }
        return .success((session, pid))
    }

    private struct SendRefusal: Error { let reason: String }

    /// Envoie un message à la session : tapé dans son terminal, écrit dans sa conversation de
    /// l'app Claude (ou, pour un choix, clic sur son bouton), sinon collé dans son app.
    func reply(_ text: String, to sessionID: String, asChoice: Bool = false) async -> ClaudeReply.Outcome {
        switch recipient(sessionID, asChoice: asChoice) {
        case .failure(let refusal): return .failed(refusal.reason)
        case .success((let session, let pid)):
            return await ClaudeReply.send(text, toProcess: pid, sessionTitle: session.title, cliID: sessionID, asChoice: asChoice)
        }
    }

    /// Envoie un message sans que tu sois là : seulement s'il part à coup sûr dans la bonne conversation.
    /// `afterLimit` : Claude Code peut afficher son menu de limite atteinte, refermé d'abord (Échap)
    /// pour ne rien y choisir.
    func sendUnattended(_ text: String, to sessionID: String, afterLimit: Bool = false) async -> ClaudeReply.Outcome {
        let (session, pid): (ClaudeCodeSession, pid_t)
        switch recipient(sessionID) {
        case .failure(let refusal): return .failed(refusal.reason)
        case .success(let found): (session, pid) = found
        }
        if afterLimit, !ClaudeReply.isInClaudeApp(pid) {
            guard case .sent = await ClaudeReply.interrupt(process: pid) else { return .failed(String(localized: "Session inaccessible")) }
            try? await Task.sleep(for: .milliseconds(600))
        }
        return await ClaudeReply.send(text, toProcess: pid, sessionTitle: session.title, cliID: sessionID, onlyIfCertain: true)
    }

    /// L'erreur sur laquelle s'est arrêtée la session, relue dans sa conversation.
    func refreshFailure(of sessionID: String) async -> ClaudeCodeSession.Failure? {
        guard let path = sessions.first(where: { $0.id == sessionID })?.transcriptPath else { return nil }
        let failure = await Task.detached(priority: .utility) {
            Self.transcriptTail(at: path).flatMap { Self.apiFailure(in: $0) }
        }.value
        if let index = sessions.firstIndex(where: { $0.id == sessionID }), sessions[index].state == .done,
            sessions[index].failure != failure
        {
            sessions[index].failure = failure
        }
        return failure
    }

    /// Interrompt ce que fait la session (comme Échap dans Claude Code).
    func interrupt(_ sessionID: String) async -> ClaudeReply.Outcome {
        guard let session = sessions.first(where: { $0.id == sessionID }), let pid = session.pid else {
            return .failed(String(localized: "Session introuvable"))
        }
        resolvePermissions(of: sessionID)
        let outcome = await ClaudeReply.interrupt(process: pid, sessionTitle: session.title)
        if case .sent = outcome {
            update(sessionID) {
                $0.state = .idle
                $0.detail = String(localized: "Interrompue")
                $0.workStartedAt = nil
            }
        }
        return outcome
    }

    /// Sessions ouvertes qui peuvent recevoir un message (processus connu), les plus récentes d'abord.
    var reachableSessions: [ClaudeCodeSession] {
        sortedSessions.filter { $0.state != .inactive && $0.pid != nil }
    }

    /// Ajoute des fichiers au message en cours de la session (sans l'envoyer).
    func attach(_ urls: [URL], to sessionID: String) async -> ClaudeReply.Outcome {
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return .failed(String(localized: "Session introuvable")) }
        guard session.state != .inactive, let pid = session.pid else { return .failed(String(localized: "Session fermée")) }
        let outcome = await ClaudeReply.attach(urls, toProcess: pid, sessionTitle: session.title, cliID: sessionID)
        reportAttach(outcome, count: urls.count, to: session)
        return outcome
    }

    /// Dit où sont allés les fichiers (l'encoche est souvent déjà refermée).
    private func reportAttach(_ outcome: ClaudeReply.Outcome, count: Int, to session: ClaudeCodeSession) {
        let what = count == 1 ? String(localized: "Fichier ajouté") : String(localized: "\(count) fichiers ajoutés")
        switch outcome {
        case .pasted(let app), .sent(let app):
            alerts?.post(
                NotchAlert(
                    icon: .symbol("paperclip", .claude), source: "Claude Code",
                    title: "\(what) · \(session.title ?? session.projectName)",
                    body: String(localized: "Complète ton message dans \(app), puis envoie-le.")))
        case .failed(let reason):
            alerts?.post(
                NotchAlert(
                    icon: .symbol("exclamationmark.triangle.fill", .orange), source: "Claude Code",
                    title: String(localized: "Fichier non envoyé"), body: reason))
        }
    }

    func dismiss(_ session: ClaudeCodeSession) {
        resolvePermissions(of: session.id)
        sessions.removeAll { $0.id == session.id }
    }

    // MARK: - Permissions

    func decide(_ permission: PendingPermission, _ decision: Decision) {
        var output: [String: Any]?
        switch decision {
        case .toggle(let label):
            permission.toggleSelection(label)
            refreshQuestion(permission)
            return
        case .submitAnswers where permission.selection.isEmpty:
            return
        case .allow:
            output = ["behavior": "allow"]
        case .allowAlways:
            output = ["behavior": "allow", "updatedPermissions": permission.alwaysRules]
        case .deny:
            output = ["behavior": "deny", "message": String(localized: "Refusé depuis Encoche.")]
        case .answer, .submitAnswers:
            if case .answer(let label) = decision {
                permission.recordAnswer(label)
            } else {
                permission.recordAnswer(permission.selectionText)
            }
            // Question suivante, dans la même notification.
            if permission.currentQuestion != nil {
                refreshQuestion(permission)
                return
            }
            // La réponse part par le hook, dans « answers » comme dans le SDK : elle arrive à la bonne
            // session sans toucher à son app (l'app Claude retire alors sa propre question).
            output = ["behavior": "allow", "updatedInput": Self.answeredInput(permission.input, answers: permission.answers)]
        case .terminal:
            output = nil
        case .approvePlan(let autoEdits):
            output = ["behavior": "allow"]
            if autoEdits {
                output?["updatedPermissions"] = [["type": "setMode", "mode": "acceptEdits", "destination": "session"]]
            }
        case .refinePlan:
            output = ["behavior": "deny", "message": String(localized: "Pas encore : continue d'affiner le plan avant de commencer.")]
        }

        let body = output.flatMap {
            try? JSONSerialization.data(withJSONObject: [
                "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": $0]
            ])
        }
        permission.reply.send(body)
        remove(permission)

        // D'autres demandes de la session attendent encore : elle reste « en attente ».
        if decision != .terminal, self.permission(for: permission.sessionID) == nil {
            update(permission.sessionID) {
                $0.state = .working
                $0.detail = permission.toolName
            }
        }
    }

    /// Notification d'une question : ses boutons décident, un clic ailleurs ouvre l'app de la session.
    private func questionAlert(_ permission: PendingPermission) -> NotchAlert? {
        let sessionID = permission.sessionID
        return ClaudeAlerts.question(
            permission,
            decide: { [weak self, weak permission] decision in
                if let permission { self?.decide(permission, decision) }
            },
            focus: { [weak self] in self?.focus(sessionID) })
    }

    /// Met à jour la notification d'une question (réponse cochée, question suivante).
    private func refreshQuestion(_ permission: PendingPermission) {
        guard let alertID = permission.alertID, var alert = questionAlert(permission) else { return }
        alert.id = alertID
        alerts?.replace(alert)
    }

    typealias Decision = PendingPermission.Decision

    func handlePermission(_ event: [String: Any], reply: HookReply) {
        currentPID = event["_claude_pid"] as? pid_t
        defer { currentPID = nil }
        guard let sessionID = event["session_id"] as? String else {
            reply.send(nil)
            return
        }
        let cwd = event["cwd"] as? String ?? ""
        if isAskSession(cwd) {
            reply.send(nil)
            return
        }

        let tool = event["tool_name"] as? String ?? String(localized: "Outil")
        let input = event["tool_input"] as? [String: Any] ?? [:]
        let permission = PendingPermission(
            sessionID: sessionID,
            projectName: ClaudeCodeSession.projectName(for: cwd),
            toolName: tool,
            summary: ClaudeActivity.summarize(tool: tool, input: input),
            suggestions: event["permission_suggestions"] as? [[String: Any]] ?? [],
            input: input,
            reply: reply
        )
        reply.onClosed = { [weak self, weak permission] in
            guard let self, let permission else { return }
            self.remove(permission)
            self.resumeAfterWithdrawal(of: permission.sessionID)
        }
        // L'appel concerné : même outil et mêmes paramètres, sinon le dernier appel de cet outil.
        let candidates = recentToolUses[sessionID, default: []].filter { $0.tool == tool }
        let key = Self.inputKey(input)
        permission.toolUseID = (candidates.last { $0.input == key } ?? candidates.last)?.id
        permissions.append(permission)
        startAnswerCheck()

        upsert(sessionID, cwd: cwd) { session in
            session.state = .waiting
            session.detail = "\(tool) · \(permission.summary)"
            if let path = event["transcript_path"] as? String, !path.isEmpty { session.transcriptPath = path }
        }

        let decide: @MainActor (Decision) -> Void = { [weak self, weak permission] decision in
            if let permission { self?.decide(permission, decision) }
        }
        let focus: @MainActor () -> Void = { [weak self] in self?.focus(sessionID) }
        // Un clic sur la notification : l'app de la session (sinon l'encoche).
        let open: @MainActor () -> Void = { [weak self] in self?.focus(sessionID) }
        // Question à choix : un bouton par réponse.
        let alert =
            questionAlert(permission)
            ?? (permission.isPlan
                ? ClaudeAlerts.plan(permission, decide: decide, focus: focus, read: { [weak self] in self?.openInNotch(sessionID) })
                : nil)
            ?? ClaudeAlerts.permission(permission, decide: decide, focus: focus, open: open)
        permission.alertID = alert.id
        postClaudeAlert(alert, of: sessionID)
    }

    /// La demande a été tranchée ailleurs (terminal, app Claude) ou abandonnée (Échap) : la session
    /// ne t'attend plus. Elle repart « au travail » ; si tu l'as interrompue, la vérification des
    /// sessions muettes le verra dans la conversation.
    private func resumeAfterWithdrawal(of sessionID: String) {
        guard permission(for: sessionID) == nil, sessions.first(where: { $0.id == sessionID })?.state == .waiting else { return }
        update(sessionID) { session in
            session.state = .working
            session.detail = nil
        }
    }

    private func remove(_ permission: PendingPermission) {
        permissions.removeAll { $0 === permission }
        if let alertID = permission.alertID { alerts?.dismiss(alertID: alertID) }
        if permissions.isEmpty {
            answerCheck?.invalidate()
            answerCheck = nil
        }
    }

    /// Filet de sécurité : si l'événement « réponse donnée » de Claude Code se perd (Encoche occupé
    /// au mauvais moment), on retrouve la réponse dans la conversation et on retire la notification.
    private func startAnswerCheck() {
        guard answerCheck == nil else { return }
        answerCheck = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAnswers() }
        }
    }

    private func checkAnswers() {
        let checks = permissions.compactMap { permission -> (id: String, path: String)? in
            guard let id = permission.toolUseID,
                let path = sessions.first(where: { $0.id == permission.sessionID })?.transcriptPath
            else { return nil }
            return (id, path)
        }
        guard !checks.isEmpty else { return }
        Task { [weak self] in
            // Lecture des fichiers hors du fil principal, une fois par conversation.
            let answered = await Task.detached(priority: .utility) {
                Dictionary(grouping: checks, by: \.path).reduce(into: Set<String>()) { answered, entry in
                    guard let text = Self.transcriptTail(at: entry.key) else { return }
                    for check in entry.value where Self.containsResult(in: text, for: check.id) {
                        answered.insert(check.id)
                    }
                }
            }.value
            guard let self, !answered.isEmpty else { return }
            for permission in self.permissions where answered.contains(permission.toolUseID ?? "") {
                permission.reply.send(nil)
                self.remove(permission)
                self.resumeAfterWithdrawal(of: permission.sessionID)
            }
        }
    }

    /// Retient l'alerte qui attend ta réponse (et retire la précédente de la session).
    private func trackWaitingAlert(_ alert: NotchAlert, of sessionID: String) {
        clearWaitingAlert(of: sessionID)
        waitingAlerts[sessionID] = alert.id
    }

    private func clearWaitingAlert(of sessionID: String) {
        if let alertID = waitingAlerts.removeValue(forKey: sessionID) { alerts?.dismiss(alertID: alertID) }
    }

    /// La session a avancé sans nous (réponse dans le terminal, annulation…) :
    /// les demandes en attente n'ont plus lieu d'être.
    private func resolvePermissions(of sessionID: String) {
        for permission in permissions where permission.sessionID == sessionID {
            permission.reply.send(nil)
            remove(permission)
        }
    }

    // MARK: - Événements

    private func isAskSession(_ cwd: String) -> Bool {
        // Les questions rapides de l'encoche passent aussi par Claude Code : on ne les liste pas.
        URL(fileURLWithPath: cwd).standardizedFileURL == ClaudeAsk.workingDirectory.standardizedFileURL
    }

    /// PID de l'événement en cours de traitement (lu par `upsert`).
    @ObservationIgnored private var currentPID: pid_t?

    func handle(_ event: [String: Any]) {
        currentPID = event["_claude_pid"] as? pid_t
        defer { currentPID = nil }
        guard let id = event["session_id"] as? String,
            let name = event["hook_event_name"] as? String
        else { return }
        let cwd = event["cwd"] as? String ?? ""
        if isAskSession(cwd) { return }

        // Nouvelle demande, fin de réponse ou de session : les demandes en attente n'ont plus lieu d'être.
        // Un outil qui avance (PreToolUse, PostToolUse) peut venir d'un agent qui travaille en parallèle :
        // seul le résultat de l'appel concerné montre que sa demande a été tranchée ailleurs.
        if ["UserPromptSubmit", "Stop", "SessionEnd", "PreCompact"].contains(name) {
            resolvePermissions(of: id)
        } else if name == "PostToolUse" {
            let toolUseID = event["tool_use_id"] as? String
            let tool = event["tool_name"] as? String
            for permission in permissions where permission.sessionID == id {
                let sameCall = permission.toolUseID.map { $0 == toolUseID } ?? (permission.toolName == tool)
                guard sameCall else { continue }
                permission.reply.send(nil)
                remove(permission)
            }
        }
        if ["PreToolUse", "PostToolUse", "UserPromptSubmit", "Stop", "SessionEnd", "PreCompact"].contains(name) {
            clearWaitingAlert(of: id)
        }

        if name == "SessionEnd" {
            recentToolUses[id] = nil
            // Gardée dans le sélecteur des dernières sessions.
            update(id) {
                $0.state = .inactive
                $0.detail = nil
                $0.pid = nil
                $0.workStartedAt = nil
            }
            trimSessions()
            return
        }

        let previousState = sessions.first { $0.id == id }?.state

        let isNew = !sessions.contains { $0.id == id }
        if let path = event["transcript_path"] as? String, !path.isEmpty {
            upsert(id, cwd: cwd) { $0.transcriptPath = path }
            // Session découverte en cours de route (Encoche relancé) : titre et demande sont dans la transcription.
            if isNew && name != "SessionStart" && name != "UserPromptSubmit" { readTranscript(of: id) }
        }

        switch name {
        case "SessionStart":
            // Après une compaction, la session reprend là où elle en était.
            let afterCompact = event["source"] as? String == "compact"
            // /compact tapé à la main : rien ne suit, la session redevient prête.
            let manualCompact = afterCompact && compactTrigger.removeValue(forKey: id) == "manual"
            upsert(id, cwd: cwd) {
                if afterCompact, !manualCompact {
                    if $0.detail == ClaudeActivity.compacting { $0.detail = nil }
                } else {
                    $0.state = .idle
                    $0.detail = nil
                    $0.workStartedAt = nil
                }
            }
            readTranscript(of: id)
        case "UserPromptSubmit":
            let prompt = (event["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            upsert(id, cwd: cwd) { session in
                session.state = .working
                session.detail = nil
                session.currentTool = nil
                session.workStartedAt = Date()
                session.promptedAt = Date()
                session.prompt = prompt?.isEmpty == false ? prompt : session.prompt
                session.agents = []
                session.activity = []
                session.lastMessage = nil
                session.choices = nil
                session.failure = nil
                session.resetChanges()
                // Plan terminé : il appartenait à la demande précédente.
                if session.plan.allSatisfy({ $0.status == .completed }) { session.plan = [] }
            }
            readTranscript(of: id)
        case "PreToolUse":
            let tool = event["tool_name"] as? String ?? ""
            let input = event["tool_input"] as? [String: Any] ?? [:]
            let toolUseID = event["tool_use_id"] as? String
            if let toolUseID {
                var list = recentToolUses[id, default: []]
                list.append(ToolUse(tool: tool, id: toolUseID, input: Self.inputKey(input)))
                recentToolUses[id] = Array(list.suffix(20))
            }
            // Une demande attend ta décision : un agent qui travaille en parallèle ne la masque pas.
            let isWaiting = permission(for: id) != nil
            upsert(id, cwd: cwd) { session in
                session.state = isWaiting ? .waiting : .working
                session.failure = nil
                session.currentTool = tool
                if session.workStartedAt == nil { session.workStartedAt = Date() }
                let description = ClaudeActivity.describe(tool: tool, input: input)
                if !isWaiting { session.detail = description }
                session.logActivity(description)
                // Tests lancés : en échec jusqu'à preuve du contraire (un échec n'envoie pas toujours PostToolUse).
                if tool == "Bash", ClaudeActivity.isTestCommand(input["command"] as? String ?? "") {
                    session.testsPassed = false
                }
                ClaudeActivity.applyPlan(tool: tool, input: input, to: &session.plan)
                if let choices = ClaudeActivity.suggestedReplies(tool: tool, input: input) { session.choices = choices }
                if ClaudeActivity.agentTools.contains(tool) {
                    let name =
                        (input["description"] as? String)
                        ?? (input["subagent_type"] as? String) ?? "Agent"
                    session.agents.append(.init(id: toolUseID ?? UUID().uuidString, name: name, isRunning: true))
                }
            }
        case "PostToolUse":
            refreshContextIfDue(id)
            let tool = event["tool_name"] as? String ?? ""
            let toolUseID = event["tool_use_id"] as? String
            let input = event["tool_input"] as? [String: Any] ?? [:]
            let failed = ClaudeActivity.didFail(event["tool_response"])
            if failed { setMood(worried: id) }
            let isWaiting = permission(for: id) != nil
            upsert(id, cwd: cwd) { session in
                session.state = isWaiting ? .waiting : .working
                if session.currentTool == tool { session.currentTool = nil }
                if tool == "Bash", ClaudeActivity.isTestCommand(input["command"] as? String ?? "") {
                    session.testsPassed = !failed
                }
                if ClaudeActivity.editTools.contains(tool), !failed,
                    let path = input["file_path"] as? String ?? input["notebook_path"] as? String
                {
                    if !session.editedFiles.contains(path) { session.editedFiles.append(path) }
                    let counts = ClaudeActivity.lineCounts(tool: tool, input: input)
                    session.linesAdded += counts.added
                    session.linesRemoved += counts.removed
                }
                guard ClaudeActivity.agentTools.contains(tool) else { return }
                // Agent lancé en arrière-plan : il continue, sa fin arrive avec « SubagentStop ».
                if input["run_in_background"] as? Bool == true { return }
                let name = input["description"] as? String
                let index =
                    session.agents.firstIndex { $0.id == toolUseID }
                    ?? session.agents.firstIndex { $0.isRunning && $0.name == name }
                if let index { session.agents[index].isRunning = false }
            }
        case "SubagentStop":
            // L'événement ne dit pas quel appel a lancé l'agent : le plus ancien encore en cours.
            update(id) { session in
                if let index = session.agents.firstIndex(where: \.isRunning) { session.agents[index].isRunning = false }
            }
        case "PreCompact":
            compactTrigger[id] = event["trigger"] as? String ?? "auto"
            upsert(id, cwd: cwd) { session in
                session.state = .working
                if session.workStartedAt == nil { session.workStartedAt = Date() }
                session.detail = ClaudeActivity.compacting
            }
        case "Notification":
            let message = event["message"] as? String ?? ""
            let type = event["notification_type"] as? String ?? ""
            // Le rappel « en attente de ta saisie » après une tâche finie n'est pas une alerte.
            if type == "idle_prompt" || message.localizedCaseInsensitiveContains("waiting for your input") {
                return
            }
            // Déjà signalée (demande de permission en cours, ou fin de tâche à l'instant) : pas de doublon.
            guard previousState != .waiting, previousState != .done else { return }
            upsert(id, cwd: cwd) {
                $0.state = .waiting
                $0.detail = message.isEmpty ? nil : ClaudeAlerts.translated(message)
            }
            let project = sessions.first { $0.id == id }?.projectName ?? "Claude Code"
            let alert = ClaudeAlerts.waiting(project: project, message: message) { [weak self] in self?.focus(id) }
            trackWaitingAlert(alert, of: id)
            postClaudeAlert(alert, of: id)
        case "Stop":
            upsert(id, cwd: cwd) { session in
                session.state = .done
                session.detail = nil
                session.currentTool = nil
                session.workStartedAt = nil
                if let reply = event["last_assistant_message"] as? String, !reply.isEmpty { session.lastMessage = reply }
                for index in session.agents.indices { session.agents[index].isRunning = false }
            }
            setMood(celebrating: id)
            announceDone(id, reply: event["last_assistant_message"] as? String)
        default:
            return
        }
    }

    private func upsert(_ id: String, cwd: String, _ change: (inout ClaudeCodeSession) -> Void) {
        var session =
            sessions.first { $0.id == id }
            ?? ClaudeCodeSession(id: id, cwd: cwd, state: .idle, detail: nil, updatedAt: Date())
        if !cwd.isEmpty { session.cwd = cwd }
        if let pid = currentPID { session.pid = pid }
        change(&session)
        session.updatedAt = Date()
        if let index = sessions.firstIndex(where: { $0.id == id }) {
            sessions[index] = session
        } else {
            sessions.append(session)
            trimSessions()
        }
    }

    private func update(_ id: String, _ change: (inout ClaudeCodeSession) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&sessions[index])
        sessions[index].updatedAt = Date()
    }

    /// Notification de fin de tâche, avec le début de la réponse de Claude.
    private func announceDone(_ id: String, reply: String?) {
        Task { [weak self] in
            guard let self else { return }
            let info = await loadTranscript(of: id)
            // La session a déjà repris pendant la lecture de la transcription.
            guard let session = sessions.first(where: { $0.id == id }), session.state == .done else { return }
            let alert = ClaudeAlerts.done(
                session, reply: reply ?? info?.lastMessage,
                choose: { [weak self] option in self?.sendChoice(option, to: id) },
                focus: { [weak self] in self?.focus(id) },
                open: { [weak self] in self?.focus(id) })
            // Réponses proposées : retirée si tu réponds directement dans Claude.
            if session.choices != nil { trackWaitingAlert(alert, of: id) }
            postClaudeAlert(alert, of: id)
        }
    }

    /// Une seule notification par événement : celles de l'app Claude (relayées comme toutes les
    /// notifications du Mac) disent la même chose, on les ignore un moment.
    /// Pas de notification quand tu es déjà dans l'app de la session (app Claude, terminal).
    private func postClaudeAlert(_ alert: NotchAlert, of sessionID: String) {
        let pid = sessions.first { $0.id == sessionID }?.pid
        // Seule une session de l'app Claude fait aussi notifier l'app Claude.
        if pid.map(ClaudeReply.isInClaudeApp) ?? true {
            alerts?.muteRelayedNotifications(from: ClaudeReply.claudeAppID)
        }
        guard isSessionAppInFront(pid) else {
            alerts?.post(alert)
            return
        }
        // Ton app est devant, mais peut-être sur une autre conversation : une demande qui attend ta
        // réponse s'affiche dès que la sienne n'est plus à l'écran.
        guard isAwaitingAnswer(alert, of: sessionID) else { return }
        Task { [weak self] in
            while let self, self.isAwaitingAnswer(alert, of: sessionID) {
                if !self.isSessionAppInFront(pid) { break }
                if await !self.isConversationShown(sessionID, pid) { break }
                try? await Task.sleep(for: Self.onScreenCheck)
            }
            guard let self, self.isAwaitingAnswer(alert, of: sessionID) else { return }
            // La question a pu avancer entre-temps (onglet Claude).
            var alert = alert
            if let permission = self.permissions.first(where: { $0.alertID == alert.id }), let current = self.questionAlert(permission) {
                let id = alert.id
                alert = current
                alert.id = id
            }
            self.alerts?.post(alert)
        }
    }

    /// Délai entre deux vérifications de la conversation affichée.
    private static let onScreenCheck: Duration = .seconds(2)

    /// La notification attend encore ta réponse (demande en cours, réponses proposées).
    private func isAwaitingAnswer(_ alert: NotchAlert, of sessionID: String) -> Bool {
        permissions.contains { $0.alertID == alert.id } || waitingAlerts[sessionID] == alert.id
    }

    /// La conversation de la session est à l'écran, son app étant devant. Dans un terminal, on ne sait
    /// pas distinguer les onglets : on considère que oui. Remplaçable dans les tests.
    @ObservationIgnored var isConversationShown: @MainActor (String, pid_t?) async -> Bool = { sessionID, pid in
        guard let pid, let app = ProcessOwner.app(of: pid), app.bundleIdentifier == ClaudeReply.claudeAppID else { return true }
        let appPID = app.processIdentifier
        return await Task.detached(priority: .utility) {
            guard let localID = ClaudeAppSessions.localID(forCLISession: sessionID) else { return false }
            return ClaudeAppBackground.isShown(localID, inAppWith: appPID)
        }.value
    }

    /// L'app qui fait tourner ce processus est au premier plan (l'app Claude, à défaut de processus connu).
    private static func isAppInFront(_ pid: pid_t?) -> Bool {
        guard let frontmost = NSWorkspace.shared.frontmostApplication else { return false }
        if let pid, let app = ProcessOwner.app(of: pid) {
            return app.processIdentifier == frontmost.processIdentifier
        }
        return frontmost.bundleIdentifier == ClaudeReply.claudeAppID
    }

    /// Envoie la réponse choisie dans la notification à la session.
    private func sendChoice(_ option: String, to id: String) {
        Task {
            let outcome = await reply(option, to: id, asChoice: true)
            if case .pasted(let app) = outcome {
                alerts?.post(
                    NotchAlert(
                        icon: .symbol("doc.on.clipboard.fill", .claude),
                        source: "Claude Code",
                        title: String(localized: "« \(option) » collé dans \(app)"),
                        body: String(localized: "Appuie sur Entrée pour l'envoyer.")
                    ))
            } else if case .failed(let reason) = outcome {
                alerts?.post(
                    NotchAlert(icon: .symbol("exclamationmark.triangle.fill", .orange), source: "Claude Code", title: reason, body: nil))
            }
        }
    }

    private func readTranscript(of id: String) {
        Task { await loadTranscript(of: id) }
    }

    /// Relit le titre de la session, sa dernière demande et la dernière réponse de Claude dans
    /// la transcription, et les range dans la session.
    @discardableResult
    private func loadTranscript(of id: String) async -> ClaudeTranscript.Info? {
        guard let path = sessions.first(where: { $0.id == id })?.transcriptPath else { return nil }
        let info = await ClaudeTranscript.read(path: path)
        update(id) { session in
            if let title = info.title { session.title = title }
            if session.prompt == nil { session.prompt = info.lastPrompt }
            if let message = info.lastMessage, session.state != .working { session.lastMessage = message }
        }
        applyContext(info, to: id)
        return info
    }

    /// Modèles déjà vus avec plus de 200 k tokens de contexte : leur fenêtre est d'1 M.
    @ObservationIgnored private(set) var largeContextModels: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "claudeLargeContextModels") ?? [])

    /// Une conversation au-delà de 200 k montre que son modèle a une grande fenêtre de contexte.
    func learnContextWindow(_ info: ClaudeTranscript.Info) {
        guard let model = info.model, let tokens = info.contextTokens, tokens > 200_000,
            largeContextModels.insert(model).inserted
        else { return }
        UserDefaults.standard.set(Array(largeContextModels).sorted(), forKey: "claudeLargeContextModels")
    }

    /// Seuil d'alerte du contexte, et seuil sous lequel il est de nouveau « libre » (après une compaction).
    static let contextAlertFraction = 0.85
    static let contextResetFraction = 0.5
    /// Sessions déjà prévenues que leur contexte est presque plein.
    @ObservationIgnored private var contextAlerted: Set<String> = []
    /// Dernière lecture de la taille du contexte par session (au plus toutes les 30 s en cours de travail).
    @ObservationIgnored private var contextReadAt: [String: Date] = [:]

    /// Range la taille du contexte dans la session (sans la compter comme une activité) et prévient
    /// une fois quand il approche de la limite.
    func applyContext(_ info: ClaudeTranscript.Info, to id: String) {
        learnContextWindow(info)
        guard let tokens = info.contextTokens, let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].contextTokens = tokens
        sessions[index].model = info.model ?? sessions[index].model
        sessions[index].contextWindow = ClaudeCodeSession.contextWindow(
            model: sessions[index].model, tokens: tokens, largeModels: largeContextModels)
        guard let fraction = sessions[index].contextFraction else { return }
        if fraction < Self.contextResetFraction { contextAlerted.remove(id) }
        guard fraction >= Self.contextAlertFraction, contextAlerted.insert(id).inserted else { return }
        let session = sessions[index]
        var alert = NotchAlert(
            icon: .symbol("gauge.with.dots.needle.100percent", .orange),
            source: "Claude Code",
            title: String(localized: "Contexte à \(Int((fraction * 100).rounded())) % · \(session.title ?? session.projectName)"),
            body: String(localized: "Claude va bientôt résumer la conversation. /compact le fait tout de suite."),
            action: .run { [weak self] in self?.focus(id) }
        )
        // Session au repos : la compaction peut partir tout de suite.
        if session.state != .working {
            alert.buttons = [
                .init(label: String(localized: "Plus tard"), role: .normal) {},
                .init(label: String(localized: "Compacter"), role: .primary) { [weak self] in
                    Task { _ = await self?.reply("/compact", to: id) }
                },
            ]
        }
        postClaudeAlert(alert, of: id)
    }

    /// Relit la taille du contexte en cours de travail, sans relire la transcription à chaque outil.
    private func refreshContextIfDue(_ id: String) {
        let now = Date()
        guard now.timeIntervalSince(contextReadAt[id] ?? .distantPast) > 30 else { return }
        contextReadAt[id] = now
        readTranscript(of: id)
    }

    /// Fait le ménage dans les sessions dont Claude Code ne donne plus de nouvelles :
    /// - processus Claude Code disparu (terminal fermé sans `SessionEnd`) : session fermée ;
    /// - interrompue avec Échap (aucun `Stop` n'est envoyé) : elle redevient prête ;
    /// - muette depuis longtemps : sans doute fermée.
    func checkSessions(now: Date = Date()) async {
        guard !isCheckingSessions else { return }
        isCheckingSessions = true
        defer { isCheckingSessions = false }

        for index in sessions.indices where sessions[index].state != .inactive {
            let session = sessions[index]
            // Un événement tout juste reçu peut venir d'un processus intermédiaire : on laisse une minute.
            guard let pid = session.pid, now.timeIntervalSince(session.updatedAt) > 60, !isProcessAlive(pid) else { continue }
            resolvePermissions(of: session.id)
            clearWaitingAlert(of: session.id)
            sessions[index].state = .inactive
            sessions[index].detail = nil
            sessions[index].pid = nil
            sessions[index].workStartedAt = nil
        }

        let quiet = sessions.filter {
            $0.state == .working && $0.transcriptPath != nil && now.timeIntervalSince($0.updatedAt) > Self.quietAfter
                && permission(for: $0.id) == nil
        }
        if !quiet.isEmpty {
            let checks = quiet.map { ($0.id, $0.transcriptPath ?? "") }
            let endings = await Task.detached(priority: .utility) {
                checks.map { id, path in
                    let tail = Self.transcriptTail(at: path)
                    return (id, tail.map(Self.ending) ?? .other, tail.flatMap { Self.apiFailure(in: $0) })
                }
            }.value
            for (id, ending, failure) in endings where ending != .other {
                // Un événement est arrivé pendant la lecture : la session a repris.
                guard let session = sessions.first(where: { $0.id == id }), session.state == .working else { continue }
                let silence = now.timeIntervalSince(session.updatedAt)
                switch ending {
                case .interrupted where silence > Self.quietAfter:
                    update(id) { session in
                        session.state = .idle
                        session.detail = String(localized: "Interrompue")
                        session.workStartedAt = nil
                        for index in session.agents.indices { session.agents[index].isRunning = false }
                    }
                // Une erreur de l'API met fin à la réponse : pas besoin d'attendre un « Stop ».
                case .answered where silence > Self.answeredAfter || failure != nil:
                    // Réponse écrite mais « Stop » perdu (erreur de l'API, Encoche occupé…).
                    update(id) { session in
                        session.state = .done
                        session.failure = failure
                        session.detail = nil
                        session.workStartedAt = nil
                        for index in session.agents.indices { session.agents[index].isRunning = false }
                    }
                default:
                    continue
                }
            }
        }

        let limit = now.addingTimeInterval(-Self.staleAfter)
        for index in sessions.indices where sessions[index].updatedAt < limit && sessions[index].state != .inactive {
            sessions[index].state = .inactive
            sessions[index].workStartedAt = nil
        }
        trimSessions()
    }

    nonisolated private static func processExists(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno != ESRCH
    }

    /// Garde les sessions actives et complète avec les plus récentes, jusqu'à `recentLimit`.
    private func trimSessions() {
        let sorted = sessions.sorted { $0.updatedAt > $1.updatedAt }
        var kept: [ClaudeCodeSession] = []
        for session in sorted where session.state != .inactive || kept.count < Self.recentLimit {
            kept.append(session)
        }
        guard kept.count != sessions.count else { return }
        sessions = kept
        // Rien à garder des sessions oubliées (les paramètres des outils peuvent être lourds).
        let ids = Set(kept.map(\.id))
        recentToolUses = recentToolUses.filter { ids.contains($0.key) }
        compactTrigger = compactTrigger.filter { ids.contains($0.key) }
        contextReadAt = contextReadAt.filter { ids.contains($0.key) }
        contextAlerted.formIntersection(ids)
    }
}
