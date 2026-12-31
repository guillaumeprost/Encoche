import Foundation
import SwiftUI
import Testing

@testable import Encoche

@MainActor
struct SmartStackTests {
    private let now = Date()

    private func message(_ title: String, from app: String = IMessage.bundleID, minutesAgo: Double = 1, thread: String? = nil)
        -> NotchAlert
    {
        var alert = NotchAlert(
            icon: .app(bundleID: app), source: "Messages", title: title, body: "Salut",
            date: now.addingTimeInterval(-minutesAgo * 60))
        alert.threadKey = thread
        return alert
    }

    private func event(_ id: String, startsIn minutes: Double) -> CalendarEvent {
        let start = now.addingTimeInterval(minutes * 60)
        return CalendarEvent(
            id: id, itemID: id, title: id, start: start, end: start.addingTimeInterval(1800), isAllDay: false, color: .blue)
    }

    private func pr(_ number: Int, checks: ClaudePRWatch.PullRequest.Checks, review: String? = nil, state: String = "OPEN")
        -> ClaudePRWatch.PullRequest
    {
        ClaudePRWatch.PullRequest(
            number: number, title: "PR \(number)", url: URL(string: "https://github.com/o/r/pull/\(number)")!,
            state: state, checks: checks, failing: [], feedbackCount: 0, lastFeedback: nil, reviewDecision: review)
    }

    @Test func ranksClaudeThenImminentMeetingThenMessages() {
        var input = SmartStack.Input(now: now)
        input.sessions = [ClaudeCodeSession(id: "s", cwd: "/p/Encoche", state: .waiting, detail: nil, updatedAt: now)]
        input.nextMeeting = event("standup", startsIn: 5)
        input.history = [message("Marie")]
        input.unread = [IMessage.bundleID: 1]
        input.reminders = [TodayReminder(id: "r", title: "Pain", due: nil, hasTime: false, list: "", color: .orange)]
        let ids = SmartStack.items(input).map(\.id)
        #expect(ids.count == 4)
        #expect(ids[0] == "claude:s")
        #expect(ids[1].hasPrefix("meeting:"))
        #expect(ids[2].hasPrefix("message:"))
        #expect(ids[3] == "reminder:r")
    }

    @Test func dayKeysSortLikeDays() {
        let calendar = Calendar(identifier: .gregorian)
        func key(_ month: Int, _ day: Int) -> String {
            SmartStack.dayKey(calendar.date(from: DateComponents(year: 2026, month: month, day: day))!, calendar: calendar)
        }
        #expect(key(1, 5) == "2026-01-05")
        #expect(key(9, 30) < key(10, 1))
    }

    @Test func aConversationKeepsItsRowWhenAMessageArrives() {
        var input = SmartStack.Input(now: now)
        input.unread = [IMessage.bundleID: 2]
        input.history = [message("Marie", minutesAgo: 3, thread: "m")]
        let before = SmartStack.items(input).map(\.rowID)
        input.history.insert(message("Marie", minutesAgo: 1, thread: "m"), at: 0)
        #expect(SmartStack.items(input).map(\.rowID) == before)
    }

    @Test func laterMeetingGoesBelowMessagesAndFarMeetingIsLeftOut() {
        var input = SmartStack.Input(now: now)
        input.history = [message("Marie")]
        input.unread = [IMessage.bundleID: 1]
        input.nextMeeting = event("later", startsIn: 40)
        #expect(SmartStack.items(input).map(\.rank) == [2, 4])
        input.nextMeeting = event("tomorrow", startsIn: 90)
        #expect(SmartStack.items(input).count == 1)
    }

    @Test func messagesGroupByConversationAndFollowTheUnreadBadge() {
        var input = SmartStack.Input(now: now)
        input.history = [
            message("Marie", minutesAgo: 1),
            message("Marie", minutesAgo: 3),
            message("Paul", minutesAgo: 5),
            message("Léa", from: WhatsApp.bundleID, minutesAgo: 2),
            message("Vieux", minutesAgo: 13 * 60),
        ]
        input.unread = [IMessage.bundleID: 5, WhatsApp.bundleID: 0]
        let items = SmartStack.items(input)
        // WhatsApp lu, et le message de plus de 12 h oublié.
        #expect(items.count == 2)
        guard case .message(let id, let count) = items[0].kind else {
            Issue.record("message attendu")
            return
        }
        #expect(id == input.history[0].id)
        #expect(count == 2)

        // Un seul non-lu : une seule conversation, la plus récente.
        input.unread = [IMessage.bundleID: 1]
        #expect(SmartStack.items(input).count == 1)
    }

    @Test func ignoresOtherNotifications() {
        var input = SmartStack.Input(now: now)
        input.history = [NotchAlert(icon: .symbol("bell.fill", .gray), source: "Système", title: "Batterie")]
        input.unread = [IMessage.bundleID: 3]
        #expect(SmartStack.items(input).isEmpty)
    }

    @Test func keepsOnlyPullRequestsThatNeedSomething() {
        var input = SmartStack.Input(now: now)
        input.pullRequests = [
            pr(1, checks: .failure),
            pr(2, checks: .success, review: "CHANGES_REQUESTED"),
            pr(3, checks: .success, review: "APPROVED"),
            pr(4, checks: .pending),
            pr(5, checks: .failure, state: "MERGED"),
        ]
        let statuses = SmartStack.items(input).compactMap { item -> SmartStack.Item.PRStatus? in
            if case .pullRequest(_, _, _, let status) = item.kind { return status }
            return nil
        }
        #expect(Set(statuses) == [.failing, .changesRequested, .ready])
    }

    @Test func dismissedItemsStayHiddenUntilSomethingNew() {
        var input = SmartStack.Input(now: now)
        input.history = [message("Marie")]
        input.unread = [IMessage.bundleID: 2]
        let first = SmartStack.items(input)
        input.dismissed = [first[0].id]
        #expect(SmartStack.items(input).isEmpty)
        // Nouveau message dans la conversation : elle revient.
        input.history.insert(message("Marie", minutesAgo: 0), at: 0)
        #expect(SmartStack.items(input).count == 1)
    }

    @Test func summarizesClickUpTasks() {
        func task(_ id: String, due: Date?) -> ClickUpTask {
            ClickUpTask(
                id: id, name: id, status: "", statusType: "open", statusColor: .gray, due: due, hasTime: false,
                priority: nil, listID: "l", listName: "")
        }
        var input = SmartStack.Input(now: now)
        input.clickUpTasks = [
            task("late", due: now.addingTimeInterval(-3 * 86_400)),
            task("today", due: Calendar.current.startOfDay(for: now).addingTimeInterval(12 * 3600)),
            task("someday", due: nil),
        ]
        #expect(SmartStack.items(input).map(\.kind) == [.clickUp(late: 1, today: 1)])
    }
}
