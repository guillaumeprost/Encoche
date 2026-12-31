import AppKit
import Observation

/// Laisse Claude Code avancer sans toi :
/// - file d'attente : les demandes préparées partent l'une après l'autre, dès que la session a fini ;
/// - quota : une session arrêtée par la limite reprend quand elle est levée ;
/// - veille : le Mac s'endort une fois tout terminé, si tu l'as demandé.
///
/// Rien ne part si Claude pose une question, s'est arrêté sur une erreur, ou si Encoche n'est pas
/// sûr de viser la bonne conversation : la file se met en pause et te le dit.
@Observable
@MainActor
final class ClaudeNight {
    struct Prompt: Codable, Identifiable, Equatable {
        var id = UUID()
        let sessionID: String
        let text: String
        var addedAt = Date()
    }

    struct Resume: Equatable {
        let failureID: String
        let date: Date
    }

    /// Pourquoi la file d'une session est en pause.
    enum Hold: Equatable {
        case question
        case error
        case unreachable(String)

        var label: String {
            switch self {
            case .question: String(localized: "Claude te pose une question")
            case .error: String(localized: "Claude s'est arrêté sur une erreur")
            case .unreachable(let reason): reason
            }
        }
    }

    enum Decision: Equatable {
        case wait
        case send
        case hold(Hold)
    }

    /// Laisse la réponse et la conversation s'écrire avant d'enchaîner.
    nonisolated static let settleDelay: TimeInterval = 6
    /// Tu es en train de taper : l'envoi, qui change de fenêtre, attend.
    nonisolated static let typingDelay: TimeInterval = 10
    /// Une demande oubliée depuis la veille ne part plus.
    nonisolated static let promptLifetime: TimeInterval = 24 * 3600
    /// Au-delà (limite de la semaine), on ne garde pas le Mac éveillé pour attendre.
    nonisolated static let longestWait: TimeInterval = 6 * 3600
    nonisolated static let retryDelay: TimeInterval = 120
    nonisolated static let maxAttempts = 15
    nonisolated static let maxResumes = 2
    nonisolated static let sleepDelay: TimeInterval = 120
    nonisolated static let resumeText = "continue"

    private(set) var queue: [Prompt] = [] {
        didSet { save() }
    }
    private(set) var holds: [String: Hold] = [:]
    private(set) var resumes: [String: Resume] = [:]
    /// Endormir le Mac une fois tout terminé (une seule fois).
    var sleepsWhenDone = false {
        didSet {
            sawActivity = false
            quietSince = nil
        }
    }

    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    @ObservationIgnored private let quota: ClaudeQuota
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let alerts: AlertCenter
    @ObservationIgnored private let storage: URL?
    @ObservationIgnored private var timer: Timer?

    /// Limites déjà traitées (reprise faite, annulée ou impossible).
    @ObservationIgnored private var handledFailures: Set<String> = []
    /// Depuis quand chaque session a fini.
    @ObservationIgnored private var doneSince: [String: Date] = [:]
    /// Message envoyé, dont on attend que la session démarre (`sent` : l'heure réelle de l'envoi).
    @ObservationIgnored private var awaitingStart: [String: (since: Date, sent: Date)] = [:]
    /// Reprises envoyées d'affilée sans que la session ait pu travailler.
    @ObservationIgnored private var resumeAttempts: [String: Int] = [:]
    @ObservationIgnored private var retryAt: [String: Date] = [:]
    @ObservationIgnored private var failedAttempts: [String: Int] = [:]
    @ObservationIgnored private var sending: Set<String> = []
    /// Fins de réponse dont l'éventuelle erreur a déjà été cherchée.
    @ObservationIgnored private var checkedDone: [String: Date] = [:]
    @ObservationIgnored private var sawActivity = false
    @ObservationIgnored private var quietSince: Date?

    // Remplaçables dans les tests.
    @ObservationIgnored var send: @MainActor (_ text: String, _ sessionID: String, _ afterLimit: Bool) async -> ClaudeReply.Outcome
    @ObservationIgnored var idleTime: @MainActor () -> TimeInterval = { ClaudeNight.secondsSinceInput() }
    @ObservationIgnored var sleepMac: @MainActor () -> Void = {
        Task { _ = await ProcessRunner.run("/usr/bin/pmset", ["sleepnow"]) }
    }

    init(
        claudeCode: ClaudeCodeMonitor, quota: ClaudeQuota, settings: AppSettings, alerts: AlertCenter,
        storage: URL? = URL.appSupport.appendingPathComponent("claude-queue.json"), runs: Bool = true
    ) {
        self.claudeCode = claudeCode
        self.quota = quota
        self.settings = settings
        self.alerts = alerts
        self.storage = storage
        send = { [weak claudeCode] text, id, afterLimit in
            await claudeCode?.sendUnattended(text, to: id, afterLimit: afterLimit) ?? .failed(String(localized: "Session introuvable"))
        }
        if let storage, let data = try? Data(contentsOf: storage),
            let saved = try? JSONDecoder().decode([Prompt].self, from: data)
        {
            queue = saved.filter { Date().timeIntervalSince($0.addedAt) < Self.promptLifetime }
        }
        guard runs else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.tick() }
            }
        }
    }

    // MARK: - File d'attente

    func enqueue(_ text: String, for sessionID: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        queue.append(Prompt(sessionID: sessionID, text: text))
    }

    func prompts(for sessionID: String) -> [Prompt] { queue.filter { $0.sessionID == sessionID } }

    func remove(_ prompt: Prompt) {
        queue.removeAll { $0.id == prompt.id }
        if prompts(for: prompt.sessionID).isEmpty { holds[prompt.sessionID] = nil }
    }

    /// « Envoyer quand même » : la prochaine demande part, malgré la question ou l'erreur.
    func sendNow(_ sessionID: String) {
        holds[sessionID] = nil
        retryAt[sessionID] = nil
        Task { await sendNext(sessionID, now: Date(), asked: true) }
    }

    func cancelResume(_ sessionID: String) {
        if let resume = resumes.removeValue(forKey: sessionID) { handledFailures.insert(resume.failureID) }
    }

    /// Le Mac doit rester éveillé (écran éteint possible) : une reprise ou une demande va partir.
    var needsMac: Bool {
        !resumes.isEmpty
            || queue.contains { prompt in
                holds[prompt.sessionID] == nil
                    && claudeCode.sessions.contains { $0.id == prompt.sessionID && ($0.state == .done || $0.state == .working) }
            }
    }

    // MARK: - Décisions

    /// Que faire de la prochaine demande de cette session ?
    nonisolated static func decision(for session: ClaudeCodeSession, doneFor: TimeInterval) -> Decision {
        switch session.state {
        // Interrompue à la main ou tout juste ouverte : c'est à toi de reprendre.
        case .working, .waiting, .idle: return .wait
        case .inactive: return .hold(.unreachable(String(localized: "Session fermée")))
        case .done: break
        }
        guard doneFor >= settleDelay else { return .wait }
        switch session.failure?.kind {
        // La reprise passe d'abord ; la demande suivra.
        case .limit: return .wait
        case .error: return .hold(.error)
        case nil: break
        }
        if session.choices != nil || session.lastMessage.map(asksQuestion) == true { return .hold(.question) }
        return .send
    }

    /// La réponse se termine par une question.
    nonisolated static func asksQuestion(_ message: String) -> Bool {
        let last = message.split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) } ?? ""
        return last.trimmingCharacters(in: CharacterSet(charactersIn: " *_`»\")")).hasSuffix("?")
    }

    /// Quand reprendre : l'heure donnée par Claude Code, sinon la fin du quota épuisé.
    nonisolated static func resumeDate(
        _ failure: ClaudeCodeSession.Failure, fiveHour: ClaudeQuota.Limit?, week: ClaudeQuota.Limit?, now: Date = Date()
    ) -> Date? {
        let full = [fiveHour, week].compactMap { $0 }.filter { $0.used >= 0.97 }.compactMap(\.resetsAt).max()
        // Une limite de la semaine épuisée l'emporte sur l'heure affichée.
        // Une fin de quota déjà passée vient d'un relevé périmé : elle ne dit rien de cette limite.
        guard let reset = [failure.resetsAt, full].compactMap({ $0 }).max() ?? fiveHour?.resetsAt.flatMap({ $0 > now ? $0 : nil })
        else { return nil }
        // Une minute de marge.
        let date = max(reset.addingTimeInterval(60), now)
        return date.timeIntervalSince(now) <= longestWait ? date : nil
    }

    // MARK: - Boucle

    func tick(now: Date = Date()) async {
        let sessions = claudeCode.sessions
        let ids = Set(sessions.map(\.id))
        doneSince = doneSince.filter { ids.contains($0.key) }
        for session in sessions {
            if session.state == .done {
                doneSince[session.id] = doneSince[session.id] ?? now
                // Réponse commencée et finie entre deux passages.
                if let sent = awaitingStart[session.id]?.sent, let prompted = session.promptedAt, prompted >= sent {
                    awaitingStart[session.id] = nil
                    doneSince[session.id] = now
                }
            } else {
                doneSince[session.id] = nil
                if session.state == .working || session.state == .waiting {
                    awaitingStart[session.id] = nil
                    holds[session.id] = nil
                    retryAt[session.id] = nil
                }
            }
            scheduleResume(session, now: now)
        }

        // Une réponse vient de finir : s'est-elle arrêtée sur une limite ou une erreur ?
        for (id, since) in doneSince where now.timeIntervalSince(since) >= Self.settleDelay && checkedDone[id] != since {
            checkedDone[id] = since
            if await claudeCode.refreshFailure(of: id) == nil { resumeAttempts[id] = nil }
        }

        for (id, start) in awaitingStart where now.timeIntervalSince(start.since) > 60 {
            awaitingStart[id] = nil
            hold(id, .unreachable(String(localized: "Claude n'a pas démarré après l'envoi")))
        }

        for (id, resume) in resumes where now >= resume.date {
            await sendResume(id, resume, now: now)
        }
        let queued = queue.map(\.sessionID).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for id in queued where holds[id] == nil && resumes[id] == nil {
            guard let session = claudeCode.sessions.first(where: { $0.id == id }) else { continue }
            switch Self.decision(for: session, doneFor: doneSince[id].map { now.timeIntervalSince($0) } ?? 0) {
            case .wait: continue
            case .hold(let reason): hold(id, reason)
            case .send:
                // L'erreur n'est connue que dans la conversation : dernière vérification.
                guard await claudeCode.refreshFailure(of: id) == nil else { continue }
                await sendNext(id, now: now)
            }
        }
        sleepIfDone(now: now)
    }

    /// `asked` : tu viens de le demander, inutile d'attendre que tu lâches le clavier.
    private func canSend(_ id: String, now: Date, asked: Bool = false) -> Bool {
        !sending.contains(id) && awaitingStart[id] == nil && now >= retryAt[id] ?? .distantPast
            && (asked || idleTime() >= Self.typingDelay)
    }

    private func sendNext(_ id: String, now: Date, asked: Bool = false) async {
        guard let prompt = queue.first(where: { $0.sessionID == id }), canSend(id, now: now, asked: asked) else { return }
        sending.insert(id)
        let sentAt = Date()
        let outcome = await send(prompt.text, id, false)
        sending.remove(id)
        guard finish(outcome, id, now: now, sentAt: sentAt) else { return }
        queue.removeAll { $0.id == prompt.id }
    }

    private func sendResume(_ id: String, _ resume: Resume, now: Date) async {
        guard let session = claudeCode.sessions.first(where: { $0.id == id }), session.state == .done,
            session.failure?.id == resume.failureID
        else {
            // Tu as repris toi-même.
            cancelResume(id)
            return
        }
        guard canSend(id, now: now) else { return }
        sending.insert(id)
        let sentAt = Date()
        let outcome = await send(Self.resumeText, id, true)
        sending.remove(id)
        guard finish(outcome, id, now: now, sentAt: sentAt) else { return }
        resumeAttempts[id, default: 0] += 1
        cancelResume(id)
    }

    /// `true` si le message est parti. Sinon on réessaie plus tard, en le signalant une fois.
    private func finish(_ outcome: ClaudeReply.Outcome, _ id: String, now: Date, sentAt: Date) -> Bool {
        switch outcome {
        case .sent:
            awaitingStart[id] = (now, sentAt)
            retryAt[id] = nil
            failedAttempts[id] = nil
            return true
        case .pasted(let app):
            // Déjà écrit dans le champ : le renvoyer le doublerait.
            hold(id, .unreachable(String(localized: "Collé dans \(app), à valider avec Entrée")))
            return true
        case .failed(let reason):
            if retryAt[id] == nil {
                post(
                    id, title: String(localized: "Envoi impossible pour l'instant"),
                    body: String(localized: "\(reason). Encoche réessaie toutes les 2 minutes."))
            }
            retryAt[id] = now.addingTimeInterval(Self.retryDelay)
            failedAttempts[id, default: 0] += 1
            // Une demi-heure d'échecs : on arrête, pour ne pas garder le Mac éveillé pour rien.
            if failedAttempts[id, default: 0] >= Self.maxAttempts {
                failedAttempts[id] = nil
                retryAt[id] = nil
                if resumes[id] != nil {
                    cancelResume(id)
                    post(id, title: String(localized: "Reprise abandonnée"), body: reason)
                }
                hold(id, .unreachable(reason))
            }
            return false
        }
    }

    private func hold(_ id: String, _ reason: Hold) {
        guard holds[id] != reason else { return }
        holds[id] = reason
        let count = prompts(for: id).count
        guard count > 0 else { return }
        let waiting = count == 1 ? String(localized: "1 demande attend") : String(localized: "\(count) demandes attendent")
        post(
            id, title: String(localized: "File d'attente en pause"),
            body: "\(reason.label). \(waiting).",
            buttons: [
                .init(label: String(localized: "Envoyer quand même"), role: .normal) { [weak self] in self?.sendNow(id) },
                .init(label: String(localized: "Ouvrir"), role: .primary) { [weak self] in self?.claudeCode.focus(id) },
            ])
    }

    private func scheduleResume(_ session: ClaudeCodeSession, now: Date) {
        guard let failure = session.failure, failure.kind == .limit, session.state == .done,
            settings.resumeAfterQuota, resumes[session.id] == nil, !handledFailures.contains(failure.id)
        else { return }
        // Toujours arrêtée après plusieurs reprises : l'heure annoncée était fausse, on ne boucle pas.
        guard resumeAttempts[session.id, default: 0] < Self.maxResumes,
            let date = Self.resumeDate(failure, fiveHour: quota.fiveHour, week: quota.week, now: now)
        else {
            handledFailures.insert(failure.id)
            post(
                session.id, title: String(localized: "Limite atteinte"),
                body: String(localized: "Elle dure trop longtemps pour une reprise automatique."))
            return
        }
        resumes[session.id] = Resume(failureID: failure.id, date: date)
        let id = session.id
        post(
            id, title: String(localized: "Limite atteinte"), body: String(localized: "Claude reprendra \(ClaudeQuota.describe(date))."),
            buttons: [
                .init(label: String(localized: "Annuler"), role: .normal) { [weak self] in self?.cancelResume(id) },
                .init(label: String(localized: "OK"), role: .primary) {},
            ])
    }

    private func post(_ id: String, title: String, body: String, buttons: [NotchAlert.Button] = []) {
        let session = claudeCode.sessions.first { $0.id == id }
        let name = session.map { $0.title ?? $0.projectName } ?? "Claude Code"
        var alert = NotchAlert(
            icon: .symbol("moon.stars.fill", .claude), source: "Claude Code", title: "\(title) · \(name)", body: body,
            action: .run { [weak self] in self?.claudeCode.focus(id) })
        alert.buttons = buttons
        alerts.post(alert)
    }

    // MARK: - Veille

    private func sleepIfDone(now: Date) {
        guard sleepsWhenDone else { return }
        if ClaudeKeepAwake.isActive(claudeCode.sessions, now: now) || needsMac || !sending.isEmpty || !awaitingStart.isEmpty {
            sawActivity = true
            quietSince = nil
            return
        }
        // Armé sans rien en cours : on attend un premier travail.
        guard sawActivity else { return }
        let since = quietSince ?? now
        quietSince = since
        guard now.timeIntervalSince(since) >= Self.sleepDelay, idleTime() >= Self.sleepDelay else { return }
        sleepsWhenDone = false
        sleepMac()
    }

    /// Temps écoulé depuis la dernière touche ou le dernier mouvement de souris.
    static func secondsSinceInput() -> TimeInterval {
        [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? 0
    }

    private func save() {
        guard let storage, let data = try? JSONEncoder().encode(queue) else { return }
        try? data.write(to: storage, options: .atomic)
    }
}
