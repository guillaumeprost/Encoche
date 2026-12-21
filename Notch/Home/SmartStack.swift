import Foundation

/// Pile de l'Accueil : ce qui demande de l'attention maintenant, le plus urgent en haut.
/// Messages non lus, Claude qui attend, réunion qui commence, PR à reprendre, rappels et tâches du jour.
enum SmartStack {
    struct Item: Identifiable, Equatable {
        enum Kind: Equatable {
            /// Une session Claude Code attend une réponse.
            case claudeWaiting(sessionID: String, project: String, detail: String?)
            /// Réunion en cours ou qui commence bientôt.
            case meeting(CalendarEvent, isNow: Bool)
            /// Dernier message d'une conversation (iMessage, WhatsApp).
            case message(alertID: UUID, count: Int)
            /// PR d'une session : CI en échec, modifications demandées, ou prête à fusionner.
            case pullRequest(url: URL, number: Int, title: String, status: PRStatus)
            case reminder(TodayReminder)
            /// Tâches ClickUp en retard et du jour.
            case clickUp(late: Int, today: Int)
        }

        enum PRStatus: Equatable { case failing, changesRequested, ready }

        let id: String
        let kind: Kind
        /// Plus petit : plus haut dans la pile.
        let rank: Int
        let date: Date
        /// Peut être retiré de la pile (jusqu'à la prochaine nouveauté).
        var isDismissible: Bool {
            switch kind {
            case .message, .pullRequest, .clickUp: true
            default: false
            }
        }
    }

    /// Apps de messagerie dont les notifications vont dans la pile.
    static let messageApps: Set<String> = [IMessage.bundleID, WhatsApp.bundleID]
    /// Au-delà, un message n'est plus « à traiter ».
    static let messageWindow: TimeInterval = 12 * 3600
    static let maxMessages = 4
    /// Une réunion qui commence dans moins d'une heure apparaît dans la pile.
    static let meetingWindow: TimeInterval = 3600
    /// En dessous, elle passe en tête.
    static let imminentMeeting: TimeInterval = 10 * 60

    struct Input {
        var now = Date()
        var sessions: [ClaudeCodeSession] = []
        var currentMeeting: CalendarEvent?
        var nextMeeting: CalendarEvent?
        var history: [NotchAlert] = []
        /// Non lus de chaque app de messagerie (pastille de l'app) : à 0, ses messages sont lus.
        var unread: [String: Int] = [:]
        var pullRequests: [ClaudePRWatch.PullRequest] = []
        var reminders: [TodayReminder] = []
        var clickUpTasks: [ClickUpTask] = []
        /// Éléments retirés à la main.
        var dismissed: Set<String> = []
    }

    static func items(_ input: Input) -> [Item] {
        let now = input.now
        var items: [Item] = []

        for session in input.sessions where session.state == .waiting {
            items.append(
                Item(
                    id: "claude:\(session.id)",
                    kind: .claudeWaiting(sessionID: session.id, project: session.projectName, detail: session.detail),
                    rank: 0, date: session.updatedAt))
        }

        if let meeting = input.currentMeeting {
            items.append(Item(id: "meeting:\(meeting.id)", kind: .meeting(meeting, isNow: true), rank: 1, date: meeting.start))
        }
        if let meeting = input.nextMeeting, meeting.id != input.currentMeeting?.id {
            let startsIn = meeting.start.timeIntervalSince(now)
            if startsIn > 0, startsIn <= meetingWindow {
                items.append(
                    Item(
                        id: "meeting:\(meeting.id)", kind: .meeting(meeting, isNow: false),
                        rank: startsIn <= imminentMeeting ? 1 : 4, date: meeting.start))
            }
        }

        items += messages(input)

        for pr in input.pullRequests where pr.state == "OPEN" {
            let status: Item.PRStatus?
            if pr.checks == .failure {
                status = .failing
            } else if pr.reviewDecision == "CHANGES_REQUESTED" {
                status = .changesRequested
            } else if pr.reviewDecision == "APPROVED", pr.checks == .success || pr.checks == .none {
                status = .ready
            } else {
                status = nil
            }
            guard let status else { continue }
            items.append(
                Item(
                    id: "pr:\(pr.url.absoluteString):\(status)",
                    kind: .pullRequest(url: pr.url, number: pr.number, title: pr.title, status: status),
                    rank: 3, date: now))
        }

        for reminder in input.reminders where !reminder.isCompleted {
            let overdue = reminder.isOverdue(now: now)
            items.append(
                Item(
                    id: "reminder:\(reminder.id)", kind: .reminder(reminder), rank: overdue ? 5 : 7,
                    date: reminder.due ?? now))
        }

        let open = input.clickUpTasks.filter { !$0.isCompleted }
        let late = open.filter { $0.isLate(now: now) }.count
        let today = open.filter { task in
            guard let due = task.due else { return false }
            return Calendar.current.isDate(due, inSameDayAs: now)
        }.count
        if late + today > 0 {
            items.append(Item(id: "clickup:\(late):\(today)", kind: .clickUp(late: late, today: today), rank: 6, date: now))
        }

        return
            items
            .filter { !input.dismissed.contains($0.id) }
            .sorted { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                // Messages : le plus récent d'abord ; le reste : le plus proche d'abord.
                if case .message = a.kind { return a.date > b.date }
                return a.date < b.date
            }
    }

    /// Dernier message de chaque conversation récente, pour les apps qui ont encore des non-lus.
    private static func messages(_ input: Input) -> [Item] {
        var seen: [String: Int] = [:]
        var picked: [(alert: NotchAlert, count: Int)] = []
        for alert in input.history {
            guard case .app(let bundleID) = alert.icon, messageApps.contains(bundleID),
                (input.unread[bundleID] ?? 0) > 0,
                input.now.timeIntervalSince(alert.date) < messageWindow
            else { continue }
            // Le fil n'est pas gardé d'un lancement à l'autre : à défaut, le titre (la conversation).
            let thread = "\(bundleID):\(alert.threadKey ?? alert.title)"
            if let index = seen[thread] {
                picked[index].count += alert.stackCount
                continue
            }
            seen[thread] = picked.count
            picked.append((alert, alert.stackCount))
        }
        // Pas plus de conversations que de messages non lus dans l'app.
        var perApp: [String: Int] = [:]
        return picked.compactMap { alert, count in
            guard case .app(let bundleID) = alert.icon else { return nil }
            let shown = perApp[bundleID, default: 0]
            guard shown < input.unread[bundleID, default: 0] else { return nil }
            perApp[bundleID] = shown + 1
            return Item(id: "message:\(alert.id)", kind: .message(alertID: alert.id, count: count), rank: 2, date: alert.date)
        }
        .prefix(maxMessages)
        .map { $0 }
    }
}
