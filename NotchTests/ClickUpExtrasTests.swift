import Foundation
import Testing

@testable import Encoche

/// Création rapide : date, heure, priorité et liste tapées dans le nom de la tâche.
struct ClickUpQuickAddTests {
    private let calendar = Calendar.current
    /// Lundi 14 décembre 2026, 10 h.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))! }
    private let lists = [
        ClickUpList(id: "1", name: "Tech task", path: "Dev"),
        ClickUpList(id: "2", name: "App Mobile", path: "Dev"),
        ClickUpList(id: "3", name: "Mobile", path: "Produit"),
    ]

    private func day(_ date: Date?) -> DateComponents? {
        date.map { calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0) }
    }

    @Test func plainTextIsForTodayAtNoon() {
        let draft = ClickUpQuickAdd.parse("Relire la PR", now: now, lists: lists)
        #expect(draft.name == "Relire la PR")
        #expect(day(draft.due) == DateComponents(year: 2026, month: 12, day: 14, hour: 12, minute: 0))
        #expect(!draft.hasTime)
        #expect(!draft.hasOptions)
    }

    @Test func readsDayTimePriorityAndList() {
        let draft = ClickUpQuickAdd.parse("Relire la PR demain à 14h30 !urgent #mobile", now: now, lists: lists)
        #expect(draft.name == "Relire la PR")
        #expect(day(draft.due) == DateComponents(year: 2026, month: 12, day: 15, hour: 14, minute: 30))
        #expect(draft.hasTime)
        #expect(draft.priority == 1)
        #expect(draft.list?.id == "3")
        let time = draft.due!.formatted(date: .omitted, time: .shortened)
        #expect(draft.summary(now: now) == "Demain \(time) · Urgente · Mobile")
    }

    @Test func weekdayIsTheNextOne() {
        // Lundi : « lundi » est la semaine suivante.
        let monday = ClickUpQuickAdd.parse("Point lundi", now: now)
        #expect(day(monday.due)?.day == 21)
        let friday = ClickUpQuickAdd.parse("Envoyer le devis pour vendredi", now: now)
        #expect(friday.name == "Envoyer le devis")
        #expect(day(friday.due)?.day == 18)
    }

    @Test func readsDatesAndDelays() {
        #expect(day(ClickUpQuickAdd.parse("Bilan 05/01", now: now).due)?.year == 2027)
        #expect(day(ClickUpQuickAdd.parse("Bilan 24/12", now: now).due)?.day == 24)
        #expect(day(ClickUpQuickAdd.parse("Relance dans 2 semaines", now: now).due)?.day == 28)
        let undated = ClickUpQuickAdd.parse("Idée sans date !basse", now: now)
        #expect(undated.due == nil)
        #expect(undated.name == "Idée")
        #expect(undated.priority == 4)
    }

    @Test func timeAloneIsToday() {
        let draft = ClickUpQuickAdd.parse("Appel 9:05", now: now)
        #expect(day(draft.due) == DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 5))
        #expect(draft.hasTime)
    }

    @Test func keepsWordsThatAreNotOptions() {
        let draft = ClickUpQuickAdd.parse("Lire le chapitre 12 ! #inconnue 25h", now: now, lists: lists)
        #expect(draft.name == "Lire le chapitre 12 ! 25h")
        #expect(draft.unknownList == "inconnue")
    }

    @Test func matchesListsIgnoringSpacesAndCase() {
        #expect(ClickUpQuickAdd.matchList("appmobile", in: lists)?.id == "2")
        #expect(ClickUpQuickAdd.matchList("TECH", in: lists)?.id == "1")
        #expect(ClickUpQuickAdd.matchList("task", in: lists)?.id == "1")
        #expect(ClickUpQuickAdd.matchList("zzz", in: lists) == nil)
    }

    @Test func parsesTimes() {
        #expect(ClickUpQuickAdd.parseTime("14h").map { [$0.hour, $0.minute] } == [14, 0])
        #expect(ClickUpQuickAdd.parseTime("8h15").map { [$0.hour, $0.minute] } == [8, 15])
        #expect(ClickUpQuickAdd.parseTime("14:") == nil)
        #expect(ClickUpQuickAdd.parseTime("24h") == nil)
        #expect(ClickUpQuickAdd.parseTime("chat") == nil)
    }
}

struct ClickUpAPITests {
    @Test func statusesFollowTheListOrder() {
        let statuses = ClickUpController.makeStatuses([
            ["status": "complete", "type": "closed", "orderindex": 3, "color": "#6bc950"],
            ["status": "to do", "type": "open", "orderindex": 0],
            ["status": "in progress", "type": "custom", "orderindex": "1"],
        ])
        #expect(statuses.map(\.name) == ["to do", "in progress", "complete"])
        #expect(statuses.last?.isDone == true)
    }

    @Test func readsTheRunningTimeEntry() throws {
        let tracking = try #require(
            ClickUpController.makeTracking(
                ["start": "1797341495000", "task": ["id": "abc", "name": "Revue"], "duration": -1200], team: "42"))
        #expect(tracking.taskID == "abc")
        #expect(tracking.teamID == "42")
        #expect(tracking.start == Date(timeIntervalSince1970: 1_797_341_495))
        #expect(ClickUpController.makeTracking(nil, team: "42") == nil)
    }

    @Test func commentsKnowWhenTheyMentionMe() throws {
        let json: [String: Any] = [
            "id": "90", "comment_text": "@Guillaume tu peux relire ?", "date": "1797341495000",
            "user": ["id": 7, "username": "Marie"],
            "comment": [["text": "@Guillaume", "type": "tag", "user": ["id": 3]], ["text": " tu peux relire ?"]],
        ]
        let comment = try #require(ClickUpController.makeComment(json, me: 3))
        #expect(comment.author == "Marie")
        #expect(comment.mentionsMe)
        #expect(ClickUpController.makeComment(json, me: 4)?.mentionsMe == false)
        #expect(ClickUpController.makeComment(["id": "1", "comment_text": "  "], me: 3) == nil)
    }

    @Test func membersComeFromTheTeams() {
        let members = ClickUpController.makeMembers([
            ["members": [["user": ["id": 1, "username": "Ana"]], ["user": ["id": 2, "email": "bob@example.com"]]]]
        ])
        #expect(members == [1: "Ana", 2: "bob@example.com"])
    }

    @Test func subtasksAreOnePerLine() {
        let answer = """
            Voici les sous-tâches :
            1. Lister les écrans concernés
            - **Écrire** les tests
            • Mettre à jour la doc

            """
        #expect(
            ClickUpController.subtaskLines(answer)
                == ["Lister les écrans concernés", "Écrire les tests", "Mettre à jour la doc"])
    }

    @Test func readsClickUpErrorMessages() {
        #expect(ClickUpController.errorMessage(Data(#"{"err":"Status not found","ECODE":"ITEM_015"}"#.utf8)) == "Status not found")
        #expect(ClickUpController.errorMessage(Data("<html>".utf8)) == nil)
        #expect(ClickUpController.describe(ClickUpError.api("Status not found")) == "Status not found")
    }

    @Test func formatsTrackedTime() {
        let start = Date(timeIntervalSince1970: 0)
        #expect(ClickUpTrackingChip.elapsed(since: start, now: Date(timeIntervalSince1970: 245)) == "4:05")
        #expect(ClickUpTrackingChip.elapsed(since: start, now: Date(timeIntervalSince1970: 3729)) == "1:02:09")
    }
}

struct ClickUpChatTests {
    @Test func readsChannels() throws {
        let channel = try #require(
            ClickUpChat.makeChannel(
                ["id": "4bja3-4275", "name": "Dev", "type": "CHANNEL", "latest_comment_at": "1797341495149"], team: "9"))
        #expect(channel.name == "Dev")
        #expect(channel.teamID == "9")
        #expect(!channel.isDirect)
        #expect(channel.latestActivity == Date(timeIntervalSince1970: 1_797_341_495.149))
        #expect(ClickUpChat.makeChannel(["id": "x", "archived": true], team: "9") == nil)
        #expect(ClickUpChat.makeChannel(["id": "d", "type": "DM"], team: "9")?.isDirect == true)
    }

    @Test func readsMessages() throws {
        let message = try #require(
            ClickUpChat.makeMessage([
                "id": "80150104003905", "content": "Les endpoints sont en ligne ;)", "user_id": "6836269",
                "date": 1_797_341_495_149, "type": "message", "has_replies": true,
            ]))
        #expect(message.authorID == 6_836_269)
        #expect(message.replies == 1)
        #expect(ClickUpChat.makeMessage(["id": "1", "content": "", "type": "message"]) == nil)
        #expect(ClickUpChat.makeMessage(["id": "1", "content": "a rejoint", "type": "system"]) == nil)
    }

    @Test func recentChannelsFirstThenByName() {
        let channels = [
            ClickUpChannel(id: "b", name: "Bêta", type: "CHANNEL", teamID: "", latestActivity: nil),
            ClickUpChannel(id: "old", name: "Old", type: "CHANNEL", teamID: "", latestActivity: Date(timeIntervalSince1970: 1)),
            ClickUpChannel(id: "a", name: "alpha", type: "CHANNEL", teamID: "", latestActivity: nil),
            ClickUpChannel(id: "new", name: "New", type: "DM", teamID: "", latestActivity: Date(timeIntervalSince1970: 9)),
        ]
        #expect(ClickUpChat.sorted(channels).map(\.id) == ["new", "old", "a", "b"])
    }

    @Test func messagesOldestFirst() {
        let messages = [
            ClickUpMessage(id: "2", text: "b", authorID: 1, date: Date(timeIntervalSince1970: 20)),
            ClickUpMessage(id: "1", text: "a", authorID: 1, date: Date(timeIntervalSince1970: 10)),
        ]
        #expect(ClickUpChat.chronological(messages).map(\.id) == ["1", "2"])
    }
}

struct ClickUpCacheTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func entriesExpire() {
        var cache = ClickUpCache()
        cache.lists = .init(value: [ClickUpList(id: "1", name: "Tech", path: "Dev")], savedAt: now)
        cache.chatNames["dm"] = .init(value: "Marie", savedAt: now)
        #expect(cache.freshLists(now: now.addingTimeInterval(3600))?.count == 1)
        #expect(cache.freshLists(now: now.addingTimeInterval(25 * 3600)) == nil)
        // Les noms du chat durent une semaine.
        #expect(cache.freshChatName(channel: "dm", now: now.addingTimeInterval(3 * 86_400)) == "Marie")
        #expect(cache.freshChatName(channel: "dm", now: now.addingTimeInterval(8 * 86_400)) == nil)
        // Une date dans le futur (horloge changée) ne compte pas comme fraîche.
        #expect(cache.freshLists(now: now.addingTimeInterval(-60)) == nil)
    }

    @Test func survivesASaveAndALoad() throws {
        let defaults = try #require(UserDefaults(suiteName: "ClickUpCacheTests"))
        defer { defaults.removePersistentDomain(forName: "ClickUpCacheTests") }
        var cache = ClickUpCache()
        cache.account = .init(
            value: .init(userID: 3, userName: "Guillaume", teamIDs: ["9"], members: [3: "Guillaume", 7: "Marie"]),
            savedAt: now)
        cache.statuses["l"] = .init(value: [ClickUpListStatus(name: "to do", type: "open", hex: "#d3d3d3")], savedAt: now)
        cache.save(to: defaults)
        #expect(ClickUpCache.load(from: defaults) == cache)
        ClickUpCache.clear(in: defaults)
        #expect(ClickUpCache.load(from: defaults) == ClickUpCache())
    }
}
