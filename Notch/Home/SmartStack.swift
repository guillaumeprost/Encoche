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
            /// Problème Sentry nouveau ou en hausse.
            case sentry(SentryIssue)
            /// Résumé de la journée, le matin et le soir.
            case summary(DaySummary)
        }

        enum PRStatus: Equatable { case failing, changesRequested, ready }

        let id: String
        let kind: Kind
        /// Plus petit : plus haut dans la pile.
        let rank: Int
        let date: Date
        /// Conversation d'un message : la ligne reste en place (et la réponse en cours de saisie)
        /// quand un nouveau message change `id`.
        var thread: String?
        var rowID: String { thread ?? id }
        /// Peut être retiré de la pile (jusqu'à la prochaine nouveauté).
        var isDismissible: Bool {
            switch kind {
            case .message, .pullRequest, .clickUp, .sentry, .summary: true
            default: false
            }
        }
        /// Peut être remis à plus tard. Une réunion, Claude qui attend ou le résumé n'ont de sens que maintenant.
        var isSnoozable: Bool {
            switch kind {
            case .message, .pullRequest, .clickUp, .sentry, .reminder: true
            case .claudeWaiting, .meeting, .summary: false
            }
        }
    }

    /// « Plus tard » : pour combien de temps.
    enum Snooze: CaseIterable, Identifiable {
        case oneHour, tomorrow

        var id: Self { self }

        var label: String {
            switch self {
            case .oneHour: String(localized: "Dans 1 heure")
            case .tomorrow: String(localized: "Demain matin")
            }
        }

        /// Demain matin : 8 h.
        func date(from now: Date, calendar: Calendar = .current) -> Date {
            let inOneHour = now.addingTimeInterval(3600)
            guard self == .tomorrow else { return inOneHour }
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            return tomorrow.flatMap { calendar.date(bySettingHour: 8, minute: 0, second: 0, of: $0) } ?? inOneHour
        }
    }

    /// Apps de messagerie dont les notifications vont dans la pile.
    static let messageApps: Set<String> = [IMessage.bundleID, WhatsApp.bundleID]
    /// Messenger : l'app de Meta (arrêtée depuis) et une app maison autour de messenger.com. Comme pour
    /// les mails, rien ne dit combien de messages restent à lire.
    static let messengerApps: Set<String> = ["com.facebook.archon", "local.messenger.mac"]
    /// Apps de mail dont les notifications vont dans la pile. Elles ne disent pas combien de mails
    /// restent à lire : un mail quitte la pile quand on ouvre l'app (ou qu'on le retire).
    static let mailApps: Set<String> = [
        "com.missiveapp.osx", "com.apple.mail", "com.readdle.smartemail-Mac", "com.microsoft.Outlook",
        "com.mimestream.Mimestream", "it.bloop.airmail2", "com.superhuman.electron",
    ]
    /// Apps dont les notifications sont vues dès qu'on ouvre l'app.
    static let seenWhenOpened = messengerApps.union(mailApps)
    static let maxMails = 3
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
        /// Mails notifiés dans la pile.
        var includeMail = false
        /// Dernière fois que chaque app est passée au premier plan.
        var lastActivated: [String: Date] = [:]
        var sentryIssues: [SentryIssue] = []
        /// Résumé de la journée (matin et soir).
        var includeSummary = false
        /// Réunions (avec une heure) du jour du résumé : aujourd'hui le matin, demain le soir.
        var summaryMeetings: [Date] = []
        /// Rappels terminés aujourd'hui.
        var remindersDone = 0
        /// Éléments retirés à la main.
        var dismissed: Set<String> = []
        /// Éléments remis à plus tard, et jusqu'à quand.
        var snoozed: [String: Date] = [:]
    }

    /// Résumé de la journée en tête de pile.
    struct DaySummary: Equatable {
        enum Period: String { case morning, evening }
        let period: Period
        /// Le matin, les réunions qui restent aujourd'hui ; le soir, celles de demain.
        var meetings = 0
        var firstMeeting: Date?
        /// Rappels encore à faire (du jour ou en retard).
        var reminders = 0
        /// Tâches ClickUp en retard ou du jour.
        var tasks = 0
        /// PR à reprendre.
        var pullRequests = 0
        /// Le soir : rappels terminés aujourd'hui.
        var remindersDone = 0

        var isEmpty: Bool { meetings + reminders + tasks + pullRequests + remindersDone == 0 }
    }

    /// Le matin (de 5 h à 11 h) et le soir (de 17 h à 22 h).
    static func summaryPeriod(_ now: Date, calendar: Calendar = .current) -> DaySummary.Period? {
        switch calendar.component(.hour, from: now) {
        case 5..<11: .morning
        case 17..<22: .evening
        default: nil
        }
    }

    /// Clé du jour, pour qu'un résumé retiré ne revienne pas avant le lendemain.
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // Avec les zéros : les clés se trient dans l'ordre des jours.
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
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

        items += conversations(input, apps: messageApps, limit: maxMessages, rank: 2) { bundleID, _ in
            (input.unread[bundleID] ?? 0) > 0
        }
        // Un message notifié avant la dernière ouverture de l'app a été vu.
        func isUnseen(_ bundleID: String, _ alert: NotchAlert) -> Bool {
            (input.lastActivated[bundleID] ?? .distantPast) < alert.date
        }
        items += conversations(input, apps: messengerApps, limit: maxMessages, rank: 2, isUnread: isUnseen)
        if input.includeMail {
            items += conversations(input, apps: mailApps, limit: maxMails, rank: 4, isUnread: isUnseen)
        }

        for issue in input.sentryIssues {
            items.append(
                Item(
                    id: "sentry:\(issue.id):\(issue.isEscalating ? "escalating" : "new")", kind: .sentry(issue), rank: 3,
                    date: issue.lastSeen ?? now))
        }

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

        if input.includeSummary, let period = summaryPeriod(now) {
            let starts = input.summaryMeetings.filter { period == .evening || $0 > now }.sorted()
            var summary = DaySummary(period: period)
            summary.meetings = starts.count
            summary.firstMeeting = starts.first
            summary.reminders = input.reminders.filter { !$0.isCompleted }.count
            summary.tasks = late + today
            if period == .morning {
                summary.pullRequests = items.filter { if case .pullRequest = $0.kind { true } else { false } }.count
            } else {
                summary.remindersDone = input.remindersDone
            }
            if !summary.isEmpty {
                // Toujours en tête : c'est l'en-tête de la journée.
                items.append(
                    Item(
                        id: "summary:\(dayKey(now)):\(period.rawValue)", kind: .summary(summary), rank: -1,
                        date: now))
            }
        }

        return
            items
            .filter { !input.dismissed.contains($0.id) && (input.snoozed[$0.id] ?? .distantPast) <= now }
            .sorted { a, b in
                if a.rank != b.rank { return a.rank < b.rank }
                // Messages : le plus récent d'abord ; le reste : le plus proche d'abord.
                if case .message = a.kind { return a.date > b.date }
                return a.date < b.date
            }
    }

    /// Dernier message de chaque conversation récente des apps données, s'il reste à lire.
    private static func conversations(
        _ input: Input, apps: Set<String>, limit: Int, rank: Int, isUnread: (String, NotchAlert) -> Bool
    ) -> [Item] {
        var seen: [String: Int] = [:]
        var picked: [(alert: NotchAlert, count: Int, thread: String)] = []
        for alert in input.history {
            guard case .app(let bundleID) = alert.icon, apps.contains(bundleID),
                isUnread(bundleID, alert),
                // Remis à plus tard : le délai repart de son retour dans la pile.
                input.now.timeIntervalSince(input.snoozed["message:\(alert.id)"] ?? alert.date) < messageWindow
            else { continue }
            // Le fil n'est pas gardé d'un lancement à l'autre : à défaut, le titre (la conversation).
            let thread = "\(bundleID):\(alert.threadKey ?? alert.title)"
            if let index = seen[thread] {
                picked[index].count += alert.stackCount
                continue
            }
            seen[thread] = picked.count
            picked.append((alert, alert.stackCount, thread))
        }
        // Pas plus de conversations que de messages non lus dans l'app (quand elle le dit).
        var perApp: [String: Int] = [:]
        return picked.compactMap { alert, count, thread in
            guard case .app(let bundleID) = alert.icon else { return nil }
            let shown = perApp[bundleID, default: 0]
            if let unread = input.unread[bundleID], shown >= unread { return nil }
            perApp[bundleID] = shown + 1
            // Certains de ces messages peuvent être déjà lus : la pastille de l'app fait foi.
            let unread = min(count, input.unread[bundleID] ?? count)
            return Item(
                id: "message:\(alert.id)", kind: .message(alertID: alert.id, count: unread), rank: rank, date: alert.date,
                thread: "thread:\(thread)")
        }
        .prefix(limit)
        .map { $0 }
    }
}

extension SmartStack.DaySummary {
    /// « 4 réunions dès 9:30 · 3 rappels · 2 tâches ClickUp » le matin ;
    /// « 2 rappels faits · 3 restent · demain 4 réunions dès 9:00 » le soir.
    var text: String {
        var parts: [String] = []
        let time = firstMeeting?.formatted(date: .omitted, time: .shortened) ?? ""
        let meetingText: String? =
            switch meetings {
            case 0: nil
            case 1: String(localized: "1 réunion à \(time)")
            default: String(localized: "\(meetings) réunions dès \(time)")
            }
        switch period {
        case .morning:
            parts.append(meetingText ?? String(localized: "Aucune réunion"))
            if reminders == 1 { parts.append(String(localized: "1 rappel")) }
            if reminders > 1 { parts.append(String(localized: "\(reminders) rappels")) }
            if tasks == 1 { parts.append(String(localized: "1 tâche ClickUp")) }
            if tasks > 1 { parts.append(String(localized: "\(tasks) tâches ClickUp")) }
            if pullRequests > 0 { parts.append(String(localized: "\(pullRequests) PR")) }
        case .evening:
            if remindersDone == 1 { parts.append(String(localized: "1 rappel fait")) }
            if remindersDone > 1 { parts.append(String(localized: "\(remindersDone) rappels faits")) }
            let left = reminders + tasks
            if left == 1 { parts.append(String(localized: "1 reste")) }
            if left > 1 { parts.append(String(localized: "\(left) restent")) }
            parts.append(meetingText.map { String(localized: "demain \($0)") } ?? String(localized: "demain sans réunion"))
        }
        return parts.joined(separator: " · ")
    }
}
