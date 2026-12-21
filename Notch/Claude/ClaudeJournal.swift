import Foundation
import Observation

/// Journal de ce que Claude Code a fait chaque jour, par projet : demandes terminées, fichiers
/// modifiés, lignes et temps de travail. Résumé dans l'encoche en fin de journée. Reste sur le Mac.
@Observable
@MainActor
final class ClaudeJournal {
    struct Entry: Codable, Equatable {
        var finished = 0
        var files: Set<String> = []
        var added = 0
        var removed = 0
        /// Secondes de travail (hors attente de ta réponse et hors veille du Mac).
        var seconds: TimeInterval = 0
    }
    /// Jour (« 2026-12-17 ») → projet → bilan.
    typealias Days = [String: [String: Entry]]

    private static let keptDays = 30
    private static let lastDayKey = "claudeJournalLastDay"

    private(set) var days: Days = [:]

    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let alerts: AlertCenter
    @ObservationIgnored private let storage: URL?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var states: [String: ClaudeCodeSession.State] = [:]
    /// Début du travail en cours, sur une horloge arrêtée pendant la veille.
    @ObservationIgnored private var workingSince: [String: TimeInterval] = [:]
    @ObservationIgnored var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    init(
        claudeCode: ClaudeCodeMonitor, settings: AppSettings, alerts: AlertCenter,
        storage: URL? = URL.appSupport.appendingPathComponent("claude-journal.json"), runs: Bool = true
    ) {
        self.claudeCode = claudeCode
        self.settings = settings
        self.alerts = alerts
        self.storage = storage
        if let storage, let data = try? Data(contentsOf: storage) {
            days = (try? JSONDecoder().decode(Days.self, from: data)) ?? [:]
        }
        guard runs else { return }
        observe()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.announceIfDue() }
        }
    }

    private func observe() {
        withObservationTracking {
            _ = claudeCode.sessions
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        record(claudeCode.sessions)
    }

    func record(_ sessions: [ClaudeCodeSession], now: Date = Date()) {
        var changed = false
        for session in sessions {
            let previous = states[session.id]
            states[session.id] = session.state
            if session.state == .working {
                if workingSince[session.id] == nil { workingSince[session.id] = uptime() }
                continue
            }
            if let start = workingSince.removeValue(forKey: session.id) {
                edit(session, now: now) { $0.seconds += max(uptime() - start, 0) }
                changed = true
            }
            // Arrêtée sur une erreur ou une limite : pas terminée.
            guard session.state == .done, previous == .working || previous == .waiting, session.failure == nil else { continue }
            edit(session, now: now) {
                $0.finished += 1
                $0.files.formUnion(session.editedFiles)
                $0.added += session.linesAdded
                $0.removed += session.linesRemoved
            }
            changed = true
        }
        if changed { save(now: now) }
    }

    private func edit(_ session: ClaudeCodeSession, now: Date, _ change: (inout Entry) -> Void) {
        change(&days[ClaudeBriefing.dayKey(now), default: [:]][session.projectName, default: Entry()])
    }

    // MARK: - Résumé

    /// Titre et une ligne par projet, le plus actif d'abord. `nil` si Claude n'a rien terminé.
    nonisolated static func summary(_ projects: [String: Entry]?) -> (title: String, lines: [String])? {
        guard let projects else { return nil }
        let finished = projects.values.reduce(0) { $0 + $1.finished }
        guard finished > 0 else { return nil }
        let total = projects.values.reduce(0) { $0 + $1.seconds }
        let lines = projects.filter { $0.value.finished > 0 }
            .sorted { ($0.value.seconds, $1.key) > ($1.value.seconds, $0.key) }
            .map { name, entry in
                var parts = [entry.finished == 1 ? String(localized: "1 demande") : String(localized: "\(entry.finished) demandes")]
                if !entry.files.isEmpty {
                    parts.append(
                        entry.files.count == 1 ? String(localized: "1 fichier") : String(localized: "\(entry.files.count) fichiers"))
                }
                if entry.added + entry.removed > 0 { parts.append("+\(entry.added) −\(entry.removed)") }
                parts.append(duration(entry.seconds))
                return "\(name) : \(parts.joined(separator: " · "))"
            }
        let done = finished == 1 ? String(localized: "1 demande terminée") : String(localized: "\(finished) demandes terminées")
        return (String(localized: "Journal : \(done) en \(duration(total))"), lines)
    }

    nonisolated static func duration(_ seconds: TimeInterval) -> String {
        ClaudeCodeSession.elapsed(since: Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: seconds))
    }

    /// Le soir, une fois par jour.
    private func announceIfDue(now: Date = Date()) {
        let day = ClaudeBriefing.dayKey(now)
        guard settings.claudeJournal, Calendar.current.component(.hour, from: now) >= settings.claudeJournalHour,
            UserDefaults.standard.string(forKey: Self.lastDayKey) != day, UserPresence.secondsSinceInput() < 60,
            Self.summary(days[day]) != nil
        else { return }
        UserDefaults.standard.set(day, forKey: Self.lastDayKey)
        show(now: now)
    }

    /// Affiche le journal du jour dans l'encoche.
    func show(now: Date = Date()) {
        let summary = Self.summary(days[ClaudeBriefing.dayKey(now)])
        alerts.post(
            NotchAlert(
                icon: .symbol("book.closed.fill", .claude), source: "Claude Code",
                title: summary?.title ?? String(localized: "Journal : rien de terminé aujourd'hui"),
                body: summary?.lines.joined(separator: "\n")))
    }

    private func save(now: Date) {
        // Les clés ne sont pas complétées par des zéros : on compare les dates.
        let kept = Set(
            (0..<Self.keptDays).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: now) }.map { ClaudeBriefing.dayKey($0) })
        days = days.filter { kept.contains($0.key) }
        guard let storage, let data = try? JSONEncoder().encode(days) else { return }
        try? data.write(to: storage, options: .atomic)
    }
}
