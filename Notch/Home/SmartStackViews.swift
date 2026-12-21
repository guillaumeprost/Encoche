import AppKit
import Observation
import SwiftUI

/// Éléments retirés de la pile à la main, partagés entre les encoches de chaque écran.
@Observable
@MainActor
final class SmartStackModel {
    private(set) var dismissed: Set<String> = []

    func dismiss(_ item: SmartStack.Item) {
        dismissed.insert(item.id)
    }
}

/// Colonne « À suivre » de l'Accueil.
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

    var body: some View {
        TimelineView(.everyMinute) { context in
            let items = SmartStack.items(input(now: context.date))
            VStack(alignment: .leading, spacing: 6) {
                header(count: items.count)
                if items.isEmpty {
                    empty
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: 3) {
                            ForEach(items) { item in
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
        SmartStack.Input(
            now: now,
            sessions: claudeCode.sessions,
            currentMeeting: calendar.currentMeeting,
            nextMeeting: calendar.nextMeeting,
            history: alerts.history,
            unread: [IMessage.bundleID: iMessage.unread, WhatsApp.bundleID: whatsApp.unread],
            pullRequests: Array(prWatch.pullRequests.values),
            reminders: reminders.access == .granted ? reminders.reminders : [],
            clickUpTasks: clickUp.hasToken ? clickUp.tasks : [],
            dismissed: model.dismissed
        )
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 4) {
            Text("À suivre")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.5))
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 4)
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 15))
            Text("Rien à signaler")
                .font(.system(size: 11))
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
    @Environment(AppSettings.self) private var settings

    let item: SmartStack.Item
    let now: Date
    @State private var hovering = false
    @State private var replying = false
    @State private var replyText = ""
    @State private var sending = false
    @FocusState private var replyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                icon.frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        if let badge {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .background(Capsule().fill(Color.blue))
                        }
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(subtitleColor)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                trailing
            }
            if replying, let alert, let reply = alert.reply {
                replyField(reply)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(hovering ? 0.1 : 0.05))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .contextMenu {
            if item.isDismissible {
                Button("Retirer de la pile") { withAnimation(.snappy) { model.dismiss(item) } }
            }
        }
        .help(help)
    }

    // MARK: - Contenu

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
                AlertIcon(icon: alert.icon, avatar: alert.avatar, badgeSize: 10)
            }
        case .pullRequest(_, _, _, let status):
            symbol("arrow.triangle.pull", prColor(status))
        case .reminder(let reminder):
            Button {
                reminders.toggle(reminder)
            } label: {
                Circle().strokeBorder(reminder.color, lineWidth: 1.5)
                    .frame(width: 14, height: 14)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Marquer comme terminé")
        case .clickUp:
            ClickUpLogo().padding(4)
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        ZStack {
            Circle().fill(color.opacity(0.2))
            Image(systemName: name)
                .font(.system(size: 10.5, weight: .semibold))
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
        }
    }

    private var badge: String? {
        guard case .message(_, let count) = item.kind, count > 1 else { return nil }
        return "\(count)"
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
            guard reminder.hasTime, let due = reminder.due else { return reminder.list }
            return due.formatted(date: .omitted, time: .shortened)
        case .clickUp(let late, let today):
            return [
                late > 0 ? String(localized: "\(late) en retard") : nil,
                today > 0 ? String(localized: "\(today) aujourd'hui") : nil,
            ]
            .compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var subtitleColor: Color {
        switch item.kind {
        case .reminder(let reminder) where reminder.isOverdue(now: now): .red
        case .clickUp(let late, _) where late > 0: .red
        case .meeting(_, false) where item.rank == 1: .orange
        default: .secondary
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
                    .controlSize(.mini)
                    .tint(.green)
            }
        case .message:
            if hovering || replying, alert?.reply != nil {
                iconButton("arrowshape.turn.up.left.fill", help: String(localized: "Répondre")) {
                    replying.toggle()
                    replyFocused = replying
                }
            }
        default:
            EmptyView()
        }
        if hovering, item.isDismissible, !replying {
            iconButton("xmark", help: String(localized: "Retirer de la pile")) {
                withAnimation(.snappy) { model.dismiss(item) }
            }
        }
    }

    private func iconButton(_ name: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.primary.opacity(0.6))
                .frame(width: 18, height: 18)
                .background(Circle().fill(.primary.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func replyField(_ reply: NotchAlert.Reply) -> some View {
        TextField(reply.placeholder, text: $replyText)
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Capsule().fill(.primary.opacity(0.08)))
            .focused($replyFocused)
            .disabled(sending)
            .onSubmit { send(reply) }
            .onExitCommand { replying = false }
    }

    private func send(_ reply: NotchAlert.Reply) {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        Task {
            let outcome = await reply.send(text)
            sending = false
            guard outcome != .failed else { return }
            replyText = ""
            replying = false
            withAnimation(.snappy) { model.dismiss(item) }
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
        }
    }
}
