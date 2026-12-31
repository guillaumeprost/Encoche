import AppKit
import Observation
import SwiftUI

/// Éléments retirés de la pile à la main, partagés entre les encoches de chaque écran.
@Observable
@MainActor
final class SmartStackModel {
    private static let summariesKey = "smartStackDismissedSummaries"
    private static let snoozedKey = "smartStackSnoozed"
    private static let sentryFoldersKey = "smartStackSentryFolders"
    private static let lastActivatedKey = "smartStackLastActivated"

    /// Les résumés retirés sont gardés d'un lancement à l'autre (pour ne pas revenir le jour même).
    private(set) var dismissed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: SmartStackModel.summariesKey) ?? [])
    /// Éléments remis à plus tard, et jusqu'à quand.
    private(set) var snoozed =
        UserDefaults.standard.dictionary(forKey: SmartStackModel.snoozedKey) as? [String: Date] ?? [:]
    /// Dossier où chaque projet Sentry a été analysé la dernière fois.
    private(set) var sentryFolders =
        UserDefaults.standard.dictionary(forKey: SmartStackModel.sentryFoldersKey) as? [String: String] ?? [:]
    /// Dernière fois que chaque app a été au premier plan (un mail est vu quand on ouvre l'app).
    private(set) var lastActivated =
        UserDefaults.standard.dictionary(forKey: SmartStackModel.lastActivatedKey) as? [String: Date] ?? [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        // Aussi quand on la quitte : ce qui est arrivé pendant qu'elle était devant a été vu.
        observers = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification].map {
            NSWorkspace.shared.notificationCenter.addObserver(forName: $0, object: nil, queue: .main) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let bundleID = app?.bundleIdentifier, SmartStack.seenWhenOpened.contains(bundleID) else { return }
                MainActor.assumeIsolated { self?.markSeen(bundleID) }
            }
        }
    }

    private func markSeen(_ bundleID: String) {
        lastActivated[bundleID] = Date()
        UserDefaults.standard.set(lastActivated, forKey: Self.lastActivatedKey)
    }

    func dismiss(_ item: SmartStack.Item) {
        dismissed.insert(item.id)
        guard case .summary = item.kind else { return }
        // Seulement les derniers jours : la liste ne grossit pas.
        let summaries = dismissed.filter { $0.hasPrefix("summary:") }.sorted().suffix(6)
        UserDefaults.standard.set(Array(summaries), forKey: Self.summariesKey)
    }

    /// Masque l'élément jusque-là ; il revient ensuite s'il est toujours d'actualité.
    func snooze(_ item: SmartStack.Item, _ delay: SmartStack.Snooze, now: Date = Date()) {
        // Les anciens sont oubliés au bout d'un jour : la liste ne grossit pas.
        snoozed = snoozed.filter { $0.value > now.addingTimeInterval(-86_400) }
        snoozed[item.id] = delay.date(from: now)
        UserDefaults.standard.set(snoozed, forKey: Self.snoozedKey)
    }

    func rememberFolder(_ cwd: String, forSentryProject slug: String) {
        sentryFolders[slug] = cwd
        UserDefaults.standard.set(sentryFolders, forKey: Self.sentryFoldersKey)
    }
}

/// Colonne « À suivre » de l'Accueil, et ses deux onglets : la pile et les messages.
struct SmartStackColumn: View {
    @Environment(SmartStackModel.self) private var model
    @Environment(AlertCenter.self) private var alerts
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(CalendarController.self) private var calendar
    @Environment(RemindersController.self) private var reminders
    @Environment(ClickUpController.self) private var clickUp
    @Environment(ClaudePRWatch.self) private var prWatch
    @Environment(IMessage.self) private var iMessage
    @Environment(WhatsApp.self) private var whatsApp
    @Environment(SentryWatch.self) private var sentry
    @Environment(WeatherController.self) private var weather
    @Environment(MessagesInbox.self) private var inbox
    @Environment(AppSettings.self) private var settings

    var body: some View {
        TimelineView(.everyMinute) { context in
            let items = SmartStack.items(input(now: context.date))
            VStack(alignment: .leading, spacing: 8) {
                header(count: items.count, now: context.date)
                if settings.homePane == .messages {
                    ConversationList(now: context.date)
                } else if items.isEmpty {
                    empty
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: 5) {
                            ForEach(items, id: \.rowID) { item in
                                SmartStackRow(item: item, now: context.date)
                                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                            }
                        }
                    }
                    .scrollIndicators(.never)
                }
            }
            .animation(.snappy, value: items)
        }
        .foregroundStyle(.primary)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func input(now: Date) -> SmartStack.Input {
        let period = settings.stackSummary ? SmartStack.summaryPeriod(now) : nil
        // Le calendrier n'est lu que quand un résumé peut s'afficher.
        let summaryDay = period == .evening ? Calendar.current.date(byAdding: .day, value: 1, to: now) : now
        let summaryMeetings = period == nil ? [] : summaryDay.map { calendar.meetingStarts(on: $0) } ?? []
        return SmartStack.Input(
            now: now,
            sessions: claudeCode.sessions,
            currentMeeting: calendar.currentMeeting,
            nextMeeting: calendar.nextMeeting,
            history: alerts.history,
            unread: [IMessage.bundleID: iMessage.unread, WhatsApp.bundleID: whatsApp.unread],
            pullRequests: Array(prWatch.pullRequests.values),
            reminders: reminders.access == .granted ? reminders.reminders : [],
            clickUpTasks: clickUp.hasToken ? clickUp.tasks : [],
            includeMail: settings.stackMail,
            lastActivated: model.lastActivated,
            sentryIssues: sentry.issues,
            includeSummary: period != nil,
            summaryMeetings: summaryMeetings,
            remindersDone: reminders.access == .granted ? reminders.completedToday : 0,
            dismissed: model.dismissed,
            snoozed: model.snoozed
        )
    }

    private func header(count: Int, now: Date) -> some View {
        HStack(spacing: 5) {
            paneButton(.stack, count: count, color: .orange)
            paneButton(.messages, count: unreadMessages(now: now), color: .blue)
            Spacer(minLength: 0)
            if let current = weather.current, let place = settings.weatherPlace {
                // La pluie qui arrive n'est écrite que s'il reste de la place (l'infobulle la garde).
                ViewThatFits(in: .horizontal) {
                    WeatherBadge(weather: current, place: place) { weather.openWeatherApp() }
                    WeatherBadge(weather: current, place: place, showsRain: false) { weather.openWeatherApp() }
                }
            }
        }
        .padding(.trailing, 4)
        .onAppear { weather.refreshIfStale() }
    }

    private func paneButton(_ pane: HomePane, count: Int, color: Color) -> some View {
        let isSelected = settings.homePane == pane
        return Button {
            withAnimation(.snappy) { settings.homePane = pane }
        } label: {
            HStack(spacing: 5) {
                Text(pane.label)
                    .foregroundStyle(isSelected ? .white : .primary.opacity(0.7))
                if count > 0 {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? .white : color)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 23)
            .background(Capsule().fill(isSelected ? AnyShapeStyle(.blue) : AnyShapeStyle(.primary.opacity(0.1))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func unreadMessages(now: Date) -> Int {
        inbox.social(history: alerts.history, lastActivated: model.lastActivated, now: now)
            .reduce(iMessage.unread + whatsApp.unread) { $0 + $1.unread }
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 20))
            Text("Rien à signaler")
                .font(.system(size: 12))
        }
        .foregroundStyle(.primary.opacity(0.4))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Une ligne de la pile : icône, titre, détail, et au survol son action rapide.
private struct SmartStackRow: View {
    @Environment(SmartStackModel.self) private var model
    @Environment(AlertCenter.self) private var alerts
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(CalendarController.self) private var calendar
    @Environment(RemindersController.self) private var reminders
    @Environment(ClaudePRWatch.self) private var prWatch
    @Environment(AppSettings.self) private var settings

    let item: SmartStack.Item
    let now: Date
    @State private var hovering = false
    @State private var replying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                icon.frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 12.5, weight: tint == nil ? .semibold : .bold))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let time, !showsActions {
                            Text(time)
                                .font(.system(size: 10.5, weight: tint == nil ? .regular : .semibold).monospacedDigit())
                                .foregroundStyle(tint ?? .primary.opacity(0.5))
                                .fixedSize()
                        }
                    }
                    HStack(spacing: 4) {
                        if let subtitle, !subtitle.isEmpty {
                            subtitleText(subtitle)
                                .font(.system(size: 11.5, weight: subtitleColor == nil ? .regular : .semibold))
                                .foregroundStyle(subtitleColor ?? .primary.opacity(tint == nil ? 0.7 : 0.95))
                                .lineLimit(isSummary ? 2 : 1)
                        }
                        Spacer(minLength: 0)
                        if let count, !showsActions { UnreadBadge(count: count) }
                    }
                }
                trailing
            }
            if replying, let alert, let reply = alert.reply {
                InlineReplyField(placeholder: reply.placeholder) { text in
                    guard await reply.send(text) != .failed else { return false }
                    withAnimation(.snappy) { model.dismiss(item) }
                    return true
                } close: {
                    replying = false
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .rowBackground(tint: tint, hovering: hovering, radius: 11)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .contextMenu {
            claudeActions
            if item.isSnoozable {
                Menu("Plus tard") { snoozeChoices }
            }
            if item.isDismissible {
                Button("Retirer de la pile") { withAnimation(.snappy) { model.dismiss(item) } }
            }
        }
        .help(help)
    }

    // MARK: - Contenu

    /// Les boutons du survol prennent la place de l'heure.
    private var showsActions: Bool { (hovering || replying) && (item.isSnoozable || item.isDismissible) }

    /// Teinte de ce qui attend une réaction maintenant ; le reste garde un fond neutre.
    private var tint: Color? {
        switch item.kind {
        case .claudeWaiting: .claude
        case .message: .blue
        case .meeting(_, let isNow) where item.rank == 1: isNow ? .green : .orange
        default: nil
        }
    }

    /// Heure du message, ou échéance du rappel.
    private var time: String? {
        switch item.kind {
        case .message: return alert.map { Conversation.shortDate($0.date, now: now) }
        case .reminder(let reminder):
            guard let due = reminder.due else { return nil }
            let isToday = Calendar.current.isDate(due, inSameDayAs: now)
            return reminder.hasTime || !isToday ? Conversation.shortDate(due, now: now) : nil
        default: return nil
        }
    }

    private func subtitleText(_ subtitle: String) -> some View {
        guard case .message = item.kind else { return MessagePreview(parts: (nil, subtitle)) }
        return MessagePreview(parts: Conversation.parts(of: subtitle, isGroup: alert?.avatar?.isGroup == true))
    }

    /// Notification du message (masquée pendant un partage d'écran).
    private var alert: NotchAlert? {
        guard let alert = originalAlert else { return nil }
        return alerts.hidesContent ? alert.redacted : alert
    }

    private var originalAlert: NotchAlert? {
        guard case .message(let id, _) = item.kind else { return nil }
        return alerts.history.first { $0.id == id }
    }

    @ViewBuilder
    private var icon: some View {
        switch item.kind {
        case .claudeWaiting:
            symbol("sparkle", .claude)
        case .meeting(let event, _):
            symbol(event.meetingURL == nil ? "calendar" : "video.fill", event.color)
        case .message:
            if let alert {
                if case .app(let bundleID) = alert.icon, let avatar = avatar(for: alert, bundleID: bundleID) {
                    ConversationAvatar(avatar: avatar, bundleID: bundleID, badgeSize: 15)
                } else {
                    AlertIcon(icon: alert.icon)
                }
            }
        case .pullRequest(_, _, _, let status):
            symbol("arrow.triangle.pull", prColor(status))
        case .reminder(let reminder):
            Button {
                reminders.toggle(reminder)
            } label: {
                Circle().strokeBorder(reminder.color, lineWidth: 1.5)
                    .frame(width: 20, height: 20)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Marquer comme terminé")
        case .clickUp:
            ClickUpLogo().padding(5)
        case .sentry(let issue):
            symbol("ladybug.fill", issue.isEscalating ? .red : .purple)
        case .summary(let summary):
            symbol(summary.period == .morning ? "sun.horizon.fill" : "moon.fill", summary.period == .morning ? .yellow : .indigo)
        }
    }

    /// Les notifications de Messenger n'ont pas de photo : au moins les initiales, comme dans Messages.
    private func avatar(for alert: NotchAlert, bundleID: String) -> AlertAvatar? {
        if let avatar = alert.avatar { return avatar }
        guard !alerts.hidesContent, SmartStack.messengerApps.contains(bundleID) else { return nil }
        return AlertAvatar(name: alert.title)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        ZStack {
            Circle().fill(color.opacity(0.2))
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private var title: String {
        switch item.kind {
        case .claudeWaiting(_, let project, _): String(localized: "Claude attend · \(project)")
        case .meeting(let event, _): event.title
        case .message: alert?.title ?? ""
        case .pullRequest(_, let number, _, let status):
            switch status {
            case .failing: String(localized: "PR #\(number) · CI en échec")
            case .changesRequested: String(localized: "PR #\(number) · modifications demandées")
            case .ready: String(localized: "PR #\(number) · prête à fusionner")
            }
        case .reminder(let reminder): reminder.title
        case .clickUp: "ClickUp"
        case .sentry(let issue): issue.title
        case .summary(let summary):
            summary.period == .morning ? String(localized: "Ta journée") : String(localized: "Fin de journée")
        }
    }

    private var isSummary: Bool {
        if case .summary = item.kind { true } else { false }
    }

    private var count: Int? {
        guard case .message(_, let count) = item.kind else { return nil }
        return count
    }

    private var subtitle: String? {
        switch item.kind {
        case .claudeWaiting(_, _, let detail):
            return detail ?? String(localized: "En attente de ta réponse")
        case .meeting(let event, let isNow):
            if isNow {
                return String(localized: "En cours · jusqu'à \(event.end.formatted(date: .omitted, time: .shortened))")
            }
            let minutes = max(Int(event.start.timeIntervalSince(now) / 60), 1)
            return String(localized: "Dans \(minutes) min · \(event.start.formatted(date: .omitted, time: .shortened))")
        case .message:
            return alert?.body
        case .pullRequest(_, _, let title, _):
            return title
        case .reminder(let reminder):
            if reminder.isOverdue(now: now) { return String(localized: "En retard") }
            return reminder.list
        case .clickUp(let late, let today):
            return [
                late > 0 ? String(localized: "\(late) en retard") : nil,
                today > 0 ? String(localized: "\(today) aujourd'hui") : nil,
            ]
            .compactMap { $0 }.joined(separator: " · ")
        case .sentry(let issue):
            let state = issue.isEscalating ? String(localized: "en hausse") : String(localized: "nouveau")
            return String(localized: "\(issue.project.slug) · \(state) · \(issue.count) év.")
        case .summary(let summary):
            return summary.text
        }
    }

    /// Couleur du détail quand il presse ; `nil` : la couleur ordinaire.
    private var subtitleColor: Color? {
        switch item.kind {
        case .reminder(let reminder) where reminder.isOverdue(now: now): .red
        case .clickUp(let late, _) where late > 0: .red
        default: nil
        }
    }

    private func prColor(_ status: SmartStack.Item.PRStatus) -> Color {
        switch status {
        case .failing: .red
        case .changesRequested: .orange
        case .ready: .green
        }
    }

    private var help: String {
        switch item.kind {
        case .claudeWaiting: String(localized: "Aller à la session")
        case .meeting: String(localized: "Ouvrir dans Calendrier")
        case .message: String(localized: "Ouvrir la conversation")
        case .pullRequest: String(localized: "Ouvrir la PR")
        case .reminder: String(localized: "Ouvrir dans Rappels")
        case .clickUp: String(localized: "Voir les tâches ClickUp")
        case .sentry: String(localized: "Ouvrir dans Sentry")
        case .summary: String(localized: "Voir le calendrier")
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private var trailing: some View {
        switch item.kind {
        case .meeting(let event, _):
            if let url = event.meetingURL {
                Button("Rejoindre") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(.green)
            }
        case .message:
            if hovering || replying, alert?.reply != nil {
                iconButton("arrowshape.turn.up.left.fill", help: String(localized: "Répondre")) {
                    replying.toggle()
                }
            }
        case .pullRequest(_, _, _, let status) where status == .ready:
            EmptyView()
        case .pullRequest, .sentry:
            if hovering {
                Menu {
                    claudeActions
                } label: {
                    rowIcon("sparkle", color: .claude)
                }
                .plainMenu()
                .help("Confier à Claude Code")
            }
        default:
            EmptyView()
        }
        if hovering, item.isSnoozable, !replying {
            Menu {
                snoozeChoices
            } label: {
                rowIcon("clock.fill")
            }
            .plainMenu()
            .help("Plus tard")
        }
        if hovering, item.isDismissible, !replying {
            iconButton("xmark", help: String(localized: "Retirer de la pile")) {
                withAnimation(.snappy) { model.dismiss(item) }
            }
        }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { rowIcon(name) }
            .buttonStyle(.plain)
            .help(help)
    }

    private func rowIcon(_ name: String, color: Color = .primary.opacity(0.6)) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 22, height: 22)
            .background(Circle().fill(.primary.opacity(0.1)))
            .contentShape(Circle())
    }

    private var snoozeChoices: some View {
        ForEach(SmartStack.Snooze.allCases) { delay in
            Button(delay.label) { withAnimation(.snappy) { model.snooze(item, delay) } }
        }
    }

    /// Ce que Claude Code peut faire de l'élément : corriger la PR, ou analyser le problème Sentry
    /// dans un dossier (celui de la dernière fois en premier).
    @ViewBuilder
    private var claudeActions: some View {
        switch item.kind {
        case .pullRequest(let url, _, _, let status) where status != .ready:
            Button(
                status == .failing
                    ? String(localized: "Corriger la CI avec Claude") : String(localized: "Traiter la relecture avec Claude")
            ) {
                handOver { await prWatch.handToClaude(url) }
            }
        case .sentry(let issue):
            Section("Analyser avec Claude Code dans") {
                ForEach(folders(for: issue), id: \.self) { cwd in
                    Button(ClaudeCodeSession.projectName(for: cwd)) { analyze(issue, in: cwd) }
                }
                Button("Choisir un dossier…") {
                    if let cwd = ClaudeTabField.chooseFolder() { analyze(issue, in: cwd) }
                }
            }
        default:
            EmptyView()
        }
    }

    private func folders(for issue: SentryIssue) -> [String] {
        let last = model.sentryFolders[issue.project.slug]
        return [last].compactMap { $0 } + claudeCode.recentProjects.filter { $0 != last }.prefix(5)
    }

    private func analyze(_ issue: SentryIssue, in cwd: String) {
        model.rememberFolder(cwd, forSentryProject: issue.project.slug)
        handOver { await claudeCode.startSession(in: cwd, prompt: ClaudePrompts.sentryIssue(issue)) }
    }

    /// Confié à Claude, l'élément laisse la place une heure ; il revient s'il est toujours là.
    private func handOver(_ start: @escaping () async -> ClaudeReply.Outcome) {
        Task {
            if case .failed(let reason) = await start() {
                alerts.post(
                    NotchAlert(
                        icon: .symbol("exclamationmark.triangle.fill", .orange), source: "Claude Code",
                        title: String(localized: "Session non lancée"), body: reason))
            } else {
                withAnimation(.snappy) { model.snooze(item, .oneHour) }
            }
        }
    }

    private func open() {
        switch item.kind {
        case .claudeWaiting(let sessionID, _, _):
            claudeCode.focus(sessionID)
        case .meeting(let event, _):
            calendar.open(event)
        case .message:
            guard let original = originalAlert else { return }
            alerts.perform(original)
            model.dismiss(item)
        case .pullRequest(let url, _, _, _):
            NSWorkspace.shared.open(url)
        case .reminder(let reminder):
            reminders.open(reminder)
        case .clickUp:
            settings.tab = .clickUp
        case .sentry(let issue):
            NSWorkspace.shared.open(issue.permalink)
        case .summary:
            settings.tab = .calendar
        }
    }
}

/// Météo dans l'en-tête de la pile : symbole, température, et la pluie qui arrive.
private struct WeatherBadge: View {
    let weather: WeatherNow
    let place: WeatherPlace
    var showsRain = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: WeatherController.symbol(code: weather.code, isDay: weather.isDay))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 10.5))
                Text("\(Int(weather.temperature.rounded()))°")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.7))
                if showsRain, let rain {
                    Text(rain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var rain: String? {
        switch weather.rain {
        case .now: String(localized: "pluie")
        case .at(let date): String(localized: "pluie \(date.formatted(date: .omitted, time: .shortened))")
        case nil: nil
        }
    }

    private var help: String {
        var parts = [place.name, WeatherController.description(code: weather.code)]
        if let low = weather.low, let high = weather.high {
            parts.append(String(localized: "min \(Int(low.rounded()))° · max \(Int(high.rounded()))°"))
        }
        return parts.joined(separator: " · ")
    }
}
