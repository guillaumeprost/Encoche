import Foundation
import Testing

@testable import Encoche

/// Activités envoyées par d'autres programmes sur `POST /activity`.
@MainActor
struct ExternalActivitiesTests {
    private func center() -> (ExternalActivities, AlertCenter) {
        let center = ExternalActivities(startsTimer: false)
        let alerts = AlertCenter(historyURL: nil)
        center.alerts = alerts
        return (center, alerts)
    }

    @Test func startsUpdatesAndFinishes() {
        let (center, alerts) = center()
        let start = Date()
        #expect(center.handle(["id": "build", "title": "Build", "color": "orange"], now: start) == nil)
        #expect(center.current?.title == "Build")
        #expect(center.current?.state == .running)
        center.handle(["id": "build", "progress": 1.7], now: start.addingTimeInterval(5))
        #expect(center.current?.progress == 1)
        #expect(center.current?.title == "Build")
        center.handle(["id": "build", "state": "done"], now: start.addingTimeInterval(65))
        #expect(center.current?.state == .done)
        #expect(alerts.history.first?.title == "Build")
        #expect(alerts.history.first?.body == "Terminé en 1 min 05 s")
        center.expire(now: start.addingTimeInterval(65 + ExternalActivities.finishedDisplay + 1))
        #expect(center.current == nil)
    }

    @Test func rejectsIncompleteRequests() {
        let (center, _) = center()
        #expect(center.handle(["title": "Sans id"]) != nil)
        #expect(center.handle(["id": "x"]) != nil)
        #expect(center.handle(["id": "x", "title": "X", "state": "bof"]) != nil)
        #expect(center.current == nil)
    }

    @Test func endRemovesSilently() {
        let (center, alerts) = center()
        center.handle(["id": "a", "title": "A"])
        center.handle(["id": "a", "state": "end"])
        #expect(center.current == nil)
        #expect(alerts.history.isEmpty)
    }

    @Test func runningActivitiesExpireWithoutNews() {
        let (center, _) = center()
        let start = Date()
        center.handle(["id": "a", "title": "A", "ttl": 30], now: start)
        center.expire(now: start.addingTimeInterval(29))
        #expect(center.current != nil)
        center.expire(now: start.addingTimeInterval(31))
        #expect(center.current == nil)
    }

    @Test func onlyWebAndFileLinksOpen() {
        #expect(ExternalActivities.safeURL("https://github.com/x/y/actions") != nil)
        #expect(ExternalActivities.safeURL("file:///tmp/build.log") != nil)
        #expect(ExternalActivities.safeURL("x-apple.systempreferences:com.apple") == nil)
        #expect(ExternalActivities.safeURL("javascript:alert(1)") == nil)
    }

    @Test func titlesStayOnOneShortLine() {
        let cleaned = ExternalActivities.clean("Build\n\u{0007}" + String(repeating: "a", count: 200))
        #expect(!cleaned.contains("\n"))
        #expect(cleaned.count == 80)
    }

    @Test func unknownSymbolKeepsTheDefault() {
        let (center, _) = center()
        center.handle(["id": "a", "title": "A", "symbol": "pas.un.symbole"])
        #expect(center.current?.symbol == "bolt.fill")
        center.handle(["id": "a", "symbol": "hammer.fill"])
        #expect(center.current?.symbol == "hammer.fill")
    }
}
