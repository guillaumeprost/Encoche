import Foundation
import Testing

@testable import Encoche

/// Mails, Sentry et résumé de la journée dans « À suivre », et la météo.
@MainActor
struct HomeExtrasTests {
    /// Un lundi à 8 h (le matin du résumé).
    private let morning = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 8))!
    private var evening: Date { morning.addingTimeInterval(11 * 3600) }

    private func mail(_ sender: String, minutesAgo: Double, now: Date) -> NotchAlert {
        NotchAlert(
            icon: .app(bundleID: "com.missiveapp.osx"), source: "Missive", title: sender, body: "Objet",
            date: now.addingTimeInterval(-minutesAgo * 60))
    }

    private func issue(_ id: String, count: Int, substatus: String = "new") -> SentryIssue {
        SentryIssue(
            id: id, shortID: "IOS-\(id)", title: "Crash \(id)", permalink: URL(string: "https://sentry.io/issues/\(id)/")!,
            count: count, substatus: substatus, project: .init(slug: "ios", name: nil))
    }

    // MARK: - Mails

    @Test func mailsStayUntilTheAppIsOpened() {
        var input = SmartStack.Input(now: morning)
        input.history = [mail("Léa", minutesAgo: 5, now: morning), mail("Paul", minutesAgo: 30, now: morning)]
        // Désactivés : rien.
        #expect(SmartStack.items(input).isEmpty)

        input.includeMail = true
        let items = SmartStack.items(input)
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.rank == 4 })

        // Missive ouverte il y a 10 min : seul le mail arrivé depuis reste.
        input.lastActivated = ["com.missiveapp.osx": morning.addingTimeInterval(-600)]
        #expect(SmartStack.items(input).count == 1)
    }

    @Test func mailsAreCapped() {
        var input = SmartStack.Input(now: morning)
        input.includeMail = true
        input.history = (0..<6).map { mail("Expéditeur \($0)", minutesAgo: Double($0 + 1), now: morning) }
        #expect(SmartStack.items(input).count == SmartStack.maxMails)
    }

    // MARK: - Messenger

    @Test func messengerMessagesStayUntilTheAppIsOpened() {
        var input = SmartStack.Input(now: morning)
        input.history = [
            NotchAlert(
                icon: .app(bundleID: "local.messenger.mac"), source: "Messenger", title: "Léa", body: "Salut",
                date: morning.addingTimeInterval(-300))
        ]
        let items = SmartStack.items(input)
        #expect(items.map(\.rank) == [2])
        input.lastActivated = ["local.messenger.mac": morning]
        #expect(SmartStack.items(input).isEmpty)
    }

    // MARK: - Plus tard

    @Test func snoozedItemsComeBackInTime() {
        var input = SmartStack.Input(now: morning)
        input.sentryIssues = [issue("1", count: 40)]
        input.snoozed = ["sentry:1:new": SmartStack.Snooze.oneHour.date(from: morning)]
        #expect(SmartStack.items(input).isEmpty)
        input.now = morning.addingTimeInterval(3600)
        #expect(SmartStack.items(input).count == 1)
    }

    @Test func tomorrowIsEightInTheMorning() {
        #expect(SmartStack.Snooze.tomorrow.date(from: evening) == morning.addingTimeInterval(86_400))
        #expect(SmartStack.Snooze.tomorrow.date(from: morning) == morning.addingTimeInterval(86_400))
    }

    /// Un message ne compte plus après 12 h : remis au lendemain, il doit quand même revenir.
    @Test func messageSnoozedUntilTomorrowComesBack() {
        var input = SmartStack.Input(now: evening)
        let alert = mail("Léa", minutesAgo: 5, now: evening)
        input.includeMail = true
        input.history = [alert]
        let back = SmartStack.Snooze.tomorrow.date(from: evening.addingTimeInterval(-3600))
        input.snoozed = ["message:\(alert.id)": back]
        #expect(SmartStack.items(input).isEmpty)
        input.now = back.addingTimeInterval(60)
        #expect(SmartStack.items(input).count == 1)
        // Sans avoir été remis à plus tard, il serait oublié.
        input.snoozed = [:]
        #expect(SmartStack.items(input).isEmpty)
    }

    @Test func onlyWhatCanWaitIsSnoozable() {
        var input = SmartStack.Input(now: morning)
        input.sessions = [ClaudeCodeSession(id: "s", cwd: "/p", state: .waiting, detail: nil, updatedAt: morning)]
        input.reminders = [TodayReminder(id: "r", title: "Pain", due: nil, hasTime: false, list: "", color: .orange)]
        #expect(SmartStack.items(input).map(\.isSnoozable) == [false, true])
    }

    // MARK: - Colonnes

    @Test func columnOrderSurvivesUnknownAndMissingColumns() {
        #expect(HomeColumn.order(from: []) == [.music, .calendar, .stack])
        #expect(HomeColumn.order(from: ["stack", "météo", "stack"]) == [.stack, .music, .calendar])
        #expect(HomeColumns(calendar: false, order: [.stack, .calendar, .music]).visible == [.stack, .music])
    }

    @Test func columnVisibilityFollowsTheAppUnlessChosen() {
        #expect(HomeColumn.Visibility.automatic.shows(appIsOpen: true))
        #expect(!HomeColumn.Visibility.automatic.shows(appIsOpen: false))
        #expect(HomeColumn.Visibility.always.shows(appIsOpen: false))
        #expect(!HomeColumn.Visibility.never.shows(appIsOpen: true))
    }

    // MARK: - Sentry

    @Test func sentryIssuesGoInTheStack() {
        var input = SmartStack.Input(now: morning)
        input.sentryIssues = [issue("1", count: 40)]
        let items = SmartStack.items(input)
        #expect(items.map(\.id) == ["sentry:1:new"])
        #expect(items[0].isDismissible)
        input.dismissed = ["sentry:1:new"]
        #expect(SmartStack.items(input).isEmpty)
        // Le même problème qui repart en hausse revient.
        input.sentryIssues = [issue("1", count: 400, substatus: "escalating")]
        #expect(SmartStack.items(input).count == 1)
    }

    @Test func sentryPromptNamesTheIssue() {
        let prompt = ClaudePrompts.sentryIssue(issue("7", count: 12))
        #expect(prompt.contains("IOS-7"))
        #expect(prompt.contains("https://sentry.io/issues/7/"))
        #expect(prompt.contains("Crash 7"))
    }

    @Test func escalatingIssuesComeFirstWithoutDuplicates() {
        let picked = SentryWatch.pick(
            new: [issue("a", count: 5), issue("b", count: 50), issue("c", count: 1)],
            escalating: [issue("c", count: 900, substatus: "escalating")], limit: 3)
        #expect(picked.map(\.id) == ["c", "b", "a"])
    }

    @Test func decodesSentryIssues() throws {
        let json = """
            [{"id":"42","shortId":"IOS-1A","title":"EXC_BAD_ACCESS","culprit":"MapView","permalink":"https://park.sentry.io/issues/42/",
              "count":"1234","userCount":56,"firstSeen":"2026-12-21T07:12:03.123456Z","lastSeen":"2026-12-21T08:00:00Z",
              "substatus":"escalating","project":{"slug":"ios","name":"iOS"}}]
            """
        let issues = try JSONDecoder().decode([SentryIssue].self, from: Data(json.utf8))
        #expect(issues.count == 1)
        #expect(issues[0].count == 1234)
        #expect(issues[0].isEscalating)
        #expect(issues[0].firstSeen != nil)
        #expect(issues[0].lastSeen != nil)
    }

    // MARK: - Résumé

    @Test func morningSummaryLeadsTheStack() {
        var input = SmartStack.Input(now: morning)
        input.includeSummary = true
        input.summaryMeetings = [morning.addingTimeInterval(3600), morning.addingTimeInterval(-3600), morning.addingTimeInterval(7200)]
        input.reminders = [TodayReminder(id: "r", title: "Pain", due: nil, hasTime: false, list: "", color: .orange)]
        let items = SmartStack.items(input)
        #expect(items.first?.id == "summary:2026-12-21:morning")
        guard case .summary(let summary) = items.first?.kind else {
            Issue.record("résumé attendu")
            return
        }
        // La réunion déjà passée ne compte pas.
        #expect(summary.meetings == 2)
        #expect(summary.firstMeeting == morning.addingTimeInterval(3600))
        #expect(summary.reminders == 1)
        #expect(summary.text.contains("2"))

        input.dismissed = ["summary:2026-12-21:morning"]
        #expect(SmartStack.items(input).first.map { if case .summary = $0.kind { true } else { false } } == false)
    }

    @Test func eveningSummaryCountsWhatIsDoneAndTomorrow() {
        var input = SmartStack.Input(now: evening)
        input.includeSummary = true
        input.remindersDone = 3
        input.summaryMeetings = [evening.addingTimeInterval(14 * 3600)]
        guard case .summary(let summary) = SmartStack.items(input).first?.kind else {
            Issue.record("résumé attendu")
            return
        }
        #expect(summary.period == .evening)
        #expect(summary.remindersDone == 3)
        #expect(summary.meetings == 1)
    }

    @Test func noSummaryAtMiddayOrWhenThereIsNothingToSay() {
        var input = SmartStack.Input(now: morning.addingTimeInterval(5 * 3600))
        input.includeSummary = true
        input.summaryMeetings = [morning.addingTimeInterval(6 * 3600)]
        #expect(SmartStack.items(input).isEmpty)

        input.now = evening
        input.summaryMeetings = []
        // Le soir sans rien de fait ni de prévu : la ligne « demain sans réunion » ne suffit pas.
        #expect(SmartStack.items(input).isEmpty)
    }

    // MARK: - Météo

    @Test func parsesForecastAndUpcomingRain() throws {
        let now = Date(timeIntervalSince1970: 1_797_847_000)
        let json = """
            {"current":{"time":1797847200,"temperature_2m":8.2,"weather_code":61,"is_day":1,"precipitation":0.0},
             "minutely_15":{"time":[1797847200,1797848100,1797849000],"precipitation":[0.0,0.05,0.4]},
             "daily":{"time":[1797807600],"temperature_2m_max":[9.4],"temperature_2m_min":[7.3]}}
            """
        let weather = try #require(WeatherController.parse(Data(json.utf8), now: now))
        #expect(weather.temperature == 8.2)
        #expect(weather.high == 9.4)
        #expect(weather.low == 7.3)
        #expect(weather.rain == .at(Date(timeIntervalSince1970: 1_797_849_000)))
        #expect(WeatherController.symbol(code: weather.code, isDay: weather.isDay) == "cloud.rain.fill")
    }

    @Test func rainingNow() throws {
        let json = """
            {"current":{"temperature_2m":3,"weather_code":63,"is_day":0,"precipitation":1.2}}
            """
        let weather = try #require(WeatherController.parse(Data(json.utf8), now: Date()))
        #expect(weather.rain == .now)
        #expect(!weather.isDay)
    }

    @Test func parsesGeocodedPlace() {
        let json = """
            {"results":[{"name":"Lyon","latitude":45.75,"longitude":4.85,"country":"France"}]}
            """
        let place = WeatherController.parsePlace(Data(json.utf8))
        #expect(place?.label == "Lyon, France")
        #expect(WeatherController.parsePlace(Data("{}".utf8)) == nil)
    }
}
