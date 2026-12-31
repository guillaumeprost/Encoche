import Foundation

/// Surveille les sessions Claude Code : deux sessions qui modifient le même fichier.
@MainActor
final class ClaudeWatch {
    /// Deux sessions qui ont modifié les mêmes fichiers.
    struct Conflict: Equatable {
        let first: String
        let second: String
        let files: [String]
    }

    /// Une session finie depuis plus longtemps ne gêne plus.
    nonisolated static let conflictWindow: TimeInterval = 3600

    private let claudeCode: ClaudeCodeMonitor
    private let settings: AppSettings
    private let alerts: AlertCenter
    private var timer: Timer?
    private var reportedConflicts: Set<String> = []

    init(claudeCode: ClaudeCodeMonitor, settings: AppSettings, alerts: AlertCenter) {
        self.claudeCode = claudeCode
        self.settings = settings
        self.alerts = alerts
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    /// Fichiers modifiés par deux sessions pendant leur demande en cours, l'une au moins au travail.
    nonisolated static func conflicts(_ sessions: [ClaudeCodeSession], now: Date = Date()) -> [Conflict] {
        let recent = sessions.filter { $0.state != .inactive && now.timeIntervalSince($0.updatedAt) < conflictWindow }
        var result: [Conflict] = []
        for (index, a) in recent.enumerated() {
            for b in recent.dropFirst(index + 1) where a.state == .working || b.state == .working {
                let files = a.editedFiles.filter(b.editedFiles.contains)
                if !files.isEmpty { result.append(Conflict(first: a.id, second: b.id, files: files)) }
            }
        }
        return result
    }

    private func check(now: Date = Date()) {
        if settings.conflictAlerts { checkConflicts(now: now) }
    }

    private func checkConflicts(now: Date) {
        for conflict in Self.conflicts(claudeCode.sessions, now: now) {
            let pair = [conflict.first, conflict.second].sorted().joined(separator: "+")
            let new = conflict.files.filter { reportedConflicts.insert("\(pair)|\($0)").inserted }
            guard !new.isEmpty, let a = session(conflict.first), let b = session(conflict.second) else { continue }
            let names = new.map { URL(fileURLWithPath: $0).lastPathComponent }
            var alert = NotchAlert(
                icon: .symbol("arrow.triangle.merge", .orange), source: "Claude Code",
                title: names.count == 1
                    ? String(localized: "Deux sessions modifient \(names[0])")
                    : String(localized: "Deux sessions modifient \(names.count) fichiers"),
                body: String(localized: "« \(name(a)) » et « \(name(b)) »")
                    + (names.count > 1 ? " : \(names.prefix(4).joined(separator: ", "))" : ""),
                action: .run { [weak self] in self?.claudeCode.focus(a.id) })
            alert.buttons = [.init(label: String(localized: "OK"), role: .normal) {}] + openButtons([a, b])
            alerts.post(alert)
        }
    }

    private func openButtons(_ sessions: [ClaudeCodeSession]) -> [NotchAlert.Button] {
        sessions.map { session in
            .init(label: String(name(session).prefix(18)), role: .normal) { [weak self] in self?.claudeCode.focus(session.id) }
        }
    }

    private func session(_ id: String) -> ClaudeCodeSession? { claudeCode.sessions.first { $0.id == id } }
    private func name(_ session: ClaudeCodeSession) -> String { session.title ?? session.projectName }
}
