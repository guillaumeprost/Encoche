import AppKit
import Observation

/// Ce que fait Claude Code pendant que tu n'es pas devant le Mac (économiseur d'écran ou écran
/// verrouillé) : une notification sur ton téléphone et un son quand une session t'attend ou
/// termine, puis un résumé dans l'encoche à ton retour. Retient aussi les sessions coupées par
/// la mise en veille du Mac, pour te les montrer au réveil.
@Observable
@MainActor
final class ClaudeAway {
    /// Ce qui s'est passé pour une session pendant ton absence.
    struct Event: Equatable {
        enum Kind: Equatable { case waiting, done }
        let sessionID: String
        let kind: Kind
        let date: Date
    }

    private(set) var isAway = false
    private(set) var awaySince: Date?
    /// Événements depuis ton départ, dans l'ordre.
    private(set) var events: [Event] = []

    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let alerts: AlertCenter
    @ObservationIgnored private let phone: ClaudePhone
    @ObservationIgnored private var screenSaverRunning = false
    @ObservationIgnored private var screenLocked = false
    /// État de chaque session à la dernière observation, pour repérer les changements.
    @ObservationIgnored private var lastStates: [String: ClaudeCodeSession.State] = [:]
    /// Sessions qui travaillaient quand le Mac s'est endormi, et l'heure de l'endormissement.
    @ObservationIgnored private var sleptAt: Date?
    @ObservationIgnored private var interrupted: [String] = []

    init(claudeCode: ClaudeCodeMonitor, settings: AppSettings, alerts: AlertCenter, phone: ClaudePhone) {
        self.phone = phone
        self.claudeCode = claudeCode
        self.settings = settings
        self.alerts = alerts
        let distributed = DistributedNotificationCenter.default()
        let pairs: [(String, @MainActor (ClaudeAway) -> Void)] = [
            (
                "com.apple.screensaver.didstart",
                {
                    $0.screenSaverRunning = true
                    $0.presenceChanged()
                }
            ),
            (
                "com.apple.screensaver.didstop",
                {
                    $0.screenSaverRunning = false
                    $0.presenceChanged()
                }
            ),
            (
                "com.apple.screenIsLocked",
                {
                    $0.screenLocked = true
                    $0.presenceChanged()
                }
            ),
            (
                "com.apple.screenIsUnlocked",
                {
                    $0.screenLocked = false
                    $0.presenceChanged()
                }
            ),
        ]
        for (name, action) in pairs {
            distributed.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
        lastStates = Dictionary(uniqueKeysWithValues: claudeCode.sessions.map { ($0.id, $0.state) })
        observe()
    }

    // MARK: - Présence

    private func presenceChanged() {
        let away = screenSaverRunning || screenLocked
        guard away != isAway else { return }
        isAway = away
        phone.isAway = away
        // Une demande attendait déjà quand tu es parti.
        if away { phone.permissionsChanged() }
        if away {
            awaySince = Date()
            events = []
        } else {
            showSummary()
            awaySince = nil
            events = []
        }
    }

    // MARK: - Sessions

    private func observe() {
        withObservationTracking {
            sessionsChanged(claudeCode.sessions)
            phone.permissionsChanged()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func sessionsChanged(_ sessions: [ClaudeCodeSession]) {
        for session in sessions {
            let previous = lastStates[session.id]
            lastStates[session.id] = session.state
            guard isAway, previous != session.state else { continue }
            switch session.state {
            case .waiting: record(.init(sessionID: session.id, kind: .waiting, date: Date()), session)
            case .done where previous == .working || previous == .waiting:
                record(.init(sessionID: session.id, kind: .done, date: Date()), session)
            default: break
            }
        }
    }

    private func record(_ event: Event, _ session: ClaudeCodeSession) {
        events.append(event)
        if settings.awaySound {
            NSSound(named: event.kind == .waiting ? "Glass" : "Hero")?.play()
        }
        // Une demande d'autorisation est envoyée à part, avec ses boutons.
        guard event.kind == .done || claudeCode.permission(for: session.id) == nil else { return }
        let message = Self.phoneMessage(event.kind, session)
        phone.notifyIfAway(title: message.title, body: message.body, urgent: event.kind == .waiting || session.failure != nil)
    }

    private static func failureMessage(_ session: ClaudeCodeSession) -> String {
        session.failure?.kind == .limit
            ? String(localized: "\(session.projectName) a atteint la limite")
            : String(localized: "\(session.projectName) s'est arrêté sur une erreur")
    }

    /// Texte envoyé au téléphone : « Notch t'attend » et ce qu'il demande.
    static func phoneMessage(_ kind: Event.Kind, _ session: ClaudeCodeSession) -> (title: String, body: String) {
        let name = session.projectName
        switch kind {
        case .waiting:
            return (String(localized: "\(name) t'attend"), session.detail ?? session.title ?? String(localized: "Claude a besoin de toi"))
        case .done where session.failure != nil:
            return (failureMessage(session), session.title ?? String(localized: "Claude n'a pas fini"))
        case .done:
            let summary = session.changeSummary.map { " · \($0)" } ?? ""
            return (
                String(localized: "\(name) a terminé\(summary)"),
                session.title ?? session.prompt.map { String($0.prefix(120)) } ?? String(localized: "Tâche terminée")
            )
        }
    }

    // MARK: - Résumé au retour

    /// « Pendant ton absence : 2 terminées (5 fichiers), 1 t'attend depuis 12 min ».
    static func summary(
        events: [Event], sessions: [ClaudeCodeSession], now: Date = Date()
    ) -> (title: String, lines: [String])? {
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Dernier événement de chaque session.
        var latest: [String: Event] = [:]
        for event in events { latest[event.sessionID] = event }
        guard !latest.isEmpty else { return nil }
        let ordered = latest.values.sorted { $0.date < $1.date }
        var lines: [String] = []
        var waiting = 0
        var done = 0
        var stopped = 0
        for event in ordered {
            guard let session = byID[event.sessionID] else { continue }
            // La session a repris depuis : son état actuel compte.
            if session.state == .waiting {
                waiting += 1
                let since = ClaudeCodeSession.elapsed(since: event.date, now: now)
                lines.append(String(localized: "\(session.projectName) t'attend depuis \(since)"))
            } else if session.state == .done, session.failure != nil {
                stopped += 1
                lines.append(failureMessage(session))
            } else if event.kind == .done || session.state == .done {
                done += 1
                let summary = session.changeSummary.map { " · \($0)" } ?? ""
                lines.append(String(localized: "\(session.projectName) a terminé\(summary)"))
            }
        }
        guard !lines.isEmpty else { return nil }
        var parts: [String] = []
        if done > 0 { parts.append(done == 1 ? String(localized: "1 terminée") : String(localized: "\(done) terminées")) }
        if stopped > 0 { parts.append(stopped == 1 ? String(localized: "1 arrêtée") : String(localized: "\(stopped) arrêtées")) }
        if waiting > 0 { parts.append(waiting == 1 ? String(localized: "1 t'attend") : String(localized: "\(waiting) t'attendent")) }
        let counts = parts.joined(separator: ", ")
        return (String(localized: "Pendant ton absence : \(counts)"), lines)
    }

    private func showSummary() {
        guard settings.awaySummary,
            let summary = Self.summary(events: events, sessions: claudeCode.sessions)
        else { return }
        // Sessions à ouvrir : celles qui t'attendent d'abord.
        let ids = events.map(\.sessionID).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let sessions = ids.compactMap { id in claudeCode.sessions.first { $0.id == id } }
            .sorted { ($0.state == .waiting ? 0 : 1) < ($1.state == .waiting ? 0 : 1) }
        var alert = NotchAlert(
            icon: .symbol("person.wave.2.fill", .claude),
            source: "Claude Code",
            title: summary.title,
            body: summary.lines.joined(separator: "\n"),
            action: sessions.first.map { first in .run { [weak self] in self?.claudeCode.focus(first.id) } })
        alert.buttons =
            [NotchAlert.Button(label: String(localized: "OK"), role: .normal) {}]
            + sessions.prefix(2).map { session in
                NotchAlert.Button(label: session.projectName, role: session.state == .waiting ? .primary : .normal) {
                    [weak self] in self?.claudeCode.focus(session.id)
                }
            }
        alerts.post(alert)
    }

    // MARK: - Veille

    private func willSleep() {
        interrupted = claudeCode.sessions.filter { $0.state == .working }.map(\.id)
        sleptAt = interrupted.isEmpty ? nil : Date()
    }

    private func didWake() {
        guard settings.sleepWarning, let sleptAt, !interrupted.isEmpty else { return }
        let ids = interrupted
        self.interrupted = []
        self.sleptAt = nil
        let sessions = ids.compactMap { id in claudeCode.sessions.first { $0.id == id } }
        guard !sessions.isEmpty else { return }
        let names = sessions.map(\.projectName).joined(separator: ", ")
        let duration = ClaudeCodeSession.elapsed(since: sleptAt)
        var alert = NotchAlert(
            icon: .symbol("moon.zzz.fill", .claude),
            source: "Claude Code",
            title: sessions.count == 1
                ? String(localized: "Claude a été mis en pause") : String(localized: "\(sessions.count) sessions mises en pause"),
            body: String(localized: "Le Mac a dormi \(duration) pendant que Claude travaillait (\(names)). Vérifie qu'il a bien repris."),
            action: .run { [weak self] in self?.claudeCode.focus(sessions[0].id) })
        alert.buttons =
            [NotchAlert.Button(label: String(localized: "OK"), role: .normal) {}]
            + sessions.prefix(2).map { session in
                NotchAlert.Button(label: session.projectName, role: .primary) { [weak self] in
                    self?.claudeCode.focus(session.id)
                }
            }
        alerts.post(alert)
    }
}

/// Notifications sur le téléphone via ntfy (app ntfy sur iPhone ou Android, abonnée au même sujet).
enum ClaudePhonePush {
    /// Un sujet difficile à deviner : sur ntfy.sh, quiconque connaît le sujet lit les messages.
    static func randomTopic() -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return "encoche-" + String((0..<16).map { _ in letters.randomElement()! })
    }

    static func url(server: String, topic: String) -> URL? {
        let trimmedTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = "https://ntfy.sh" }
        while base.hasSuffix("/") { base.removeLast() }
        guard !trimmedTopic.isEmpty,
            trimmedTopic.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }
        return URL(string: "\(base)/\(trimmedTopic)")
    }
}
