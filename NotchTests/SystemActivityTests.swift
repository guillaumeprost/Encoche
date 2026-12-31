import Foundation
import Testing

@testable import Encoche

struct AirDropWatcherTests {
    @Test func recognizesTheSharingServiceQuarantine() {
        #expect(AirDropWatcher.quarantineAgent("0081;6ae765cf;sharingd;C2FA31A3-1511-4A02") == "sharingd")
        #expect(AirDropWatcher.quarantineAgent("0083;6ae765cf;Safari;") == "Safari")
        #expect(AirDropWatcher.quarantineAgent("0081") == nil)
    }

    @Test func skipsFilesStillBeingWritten() {
        #expect(AirDropWatcher.isPartial("film.mov.download"))
        #expect(AirDropWatcher.isPartial("archive.zip.crdownload"))
        #expect(AirDropWatcher.isPartial(".DS_Store"))
        #expect(!AirDropWatcher.isPartial("IMG_3670.HEIC"))
    }

    @Test func namesTheBatch() {
        let photo = URL(fileURLWithPath: "/tmp/IMG_1.HEIC")
        #expect(AirDropWatcher.title(for: [photo]) == "IMG_1.HEIC reçu")
        #expect(AirDropWatcher.title(for: [photo, URL(fileURLWithPath: "/tmp/IMG_2.dng")]) == "2 photos reçues")
        #expect(AirDropWatcher.title(for: [photo, URL(fileURLWithPath: "/tmp/notes.pdf")]) == "2 fichiers reçus")
    }
}

struct MicLevelTests {
    @Test func mapsDecibelsToTheMeter() {
        #expect(MicLevelMonitor.normalized(decibels: -80) == 0)
        #expect(MicLevelMonitor.normalized(decibels: -30) == 0.5)
        #expect(MicLevelMonitor.normalized(decibels: 0) == 1)
    }
}

@MainActor
struct HomeColumnsTests {
    @Test func keepsTheUsualHomeWidth() {
        // Musique, calendrier et pile « À suivre », séparés.
        #expect(HomeColumns().contentWidth == 310 + 210 + 300 + 2 * HomeColumns.separatorWidth)
        #expect(HomeColumns().contentWidth + NotchViewModel.contentPadding <= NotchViewModel.maxOpenBodyWidth)
    }

    @Test func shrinksWithTheClosedApps() {
        #expect(HomeColumns(music: true, calendar: false).contentWidth == 310 + 300 + HomeColumns.separatorWidth)
        #expect(HomeColumns(music: false, calendar: false).contentWidth == HomeColumns.stackWidth)
    }
}

struct VPNMonitorTests {
    @Test func recognizesVPNServices() {
        #expect(VPNMonitor.isVPN(type: "IPSec", subtype: nil))
        #expect(VPNMonitor.isVPN(type: "VPN", subtype: nil))
        #expect(VPNMonitor.isVPN(type: "PPP", subtype: "L2TP"))
        #expect(!VPNMonitor.isVPN(type: "PPP", subtype: "Ethernet"))
        #expect(!VPNMonitor.isVPN(type: "Ethernet", subtype: nil))
        #expect(!VPNMonitor.isVPN(type: "IEEE80211", subtype: nil))
    }

    @Test func recognizesTunnelInterfaces() {
        #expect(VPNMonitor.isTunnelInterface("utun4"))
        #expect(VPNMonitor.isTunnelInterface("tun0"))
        #expect(VPNMonitor.isTunnelInterface("ppp0"))
        #expect(!VPNMonitor.isTunnelInterface("en0"))
        #expect(!VPNMonitor.isTunnelInterface("utun"))
        #expect(!VPNMonitor.isTunnelInterface("bridge0"))
    }
}

struct ClaudeScreenSaverTests {
    private let now = Date()

    private func session(_ id: String, _ state: ClaudeCodeSession.State, ago: TimeInterval = 0) -> ClaudeCodeSession {
        ClaudeCodeSession(id: id, cwd: "/tmp/\(id)", state: state, updatedAt: now.addingTimeInterval(-ago))
    }

    @Test func lockScreenShowsWaitingThenWorkingThenJustFinished() {
        let sessions = [
            session("done", .done, ago: 60), session("work", .working), session("old", .done, ago: 600),
            session("wait", .waiting), session("idle", .idle),
        ]
        #expect(LockClaudeContent.sessions(sessions, showWorking: true, now: now).map(\.id) == ["wait", "work"])
        #expect(
            LockClaudeContent.sessions([sessions[0], sessions[1], sessions[2]], showWorking: true, now: now).map(\.id)
                == ["work", "done"])
        #expect(LockClaudeContent.sessions(sessions, showWorking: false, now: now).map(\.id) == ["wait"])
    }

    @Test func lockScreenStatusTellsHowLongAndHowItEnded() {
        var working = session("a", .working, ago: 30)
        working.workStartedAt = now.addingTimeInterval(-720)
        #expect(LockClaudeContent.status(working, now: now) == "depuis 12 min")
        #expect(LockClaudeContent.status(session("b", .waiting, ago: 90), now: now) == "depuis 1 min")
        var done = session("c", .done)
        #expect(LockClaudeContent.status(done, now: now) == "Terminé ✓")
        done.testsPassed = false
        #expect(LockClaudeContent.status(done, now: now) == "Terminé ✓ · tests ✗")
        done.failure = .init(id: "x", kind: .limit)
        #expect(LockClaudeContent.status(done, now: now) == "Limite atteinte")
    }

    @Test func showsActiveAndRecentlyFinishedSessions() {
        let sessions = [
            session("wait", .waiting), session("work", .working), session("done", .done, ago: 60),
            session("old", .done, ago: 3600), session("idle", .idle), session("closed", .inactive),
        ]
        #expect(ClaudeScreenSaverContent.sessions(sessions, now: now).map(\.id) == ["wait", "work", "done"])
    }

    @Test func headlineFollowsTheMostUrgentSession() {
        #expect(ClaudeScreenSaverContent.headline([session("a", .working)]) == "Claude travaille")
        #expect(ClaudeScreenSaverContent.headline([session("a", .working), session("b", .waiting)]) == "Claude t'attend")
        #expect(ClaudeScreenSaverContent.headline([session("a", .working), session("b", .working)]) == "Claude travaille sur 2 sessions")
        #expect(ClaudeScreenSaverContent.headline([session("a", .done)]) == "Claude a terminé")
        #expect(ClaudeScreenSaverContent.headline([]) == "Claude se repose")
    }

    @Test func restingSceneRemembersTheLastFinishedSessions() {
        let sessions = [
            session("old", .done, ago: 13 * 3600), session("a", .done, ago: 3600), session("work", .working),
            session("b", .done, ago: 600), session("idle", .idle),
        ]
        #expect(ClaudeScreenSaverContent.resting(sessions, now: now).map(\.id) == ["b", "a"])
        #expect(ClaudeScreenSaverContent.mood([], workingMood: nil, celebrating: false, now: now) == .sleeping)
    }

    @Test func keepsTheMacAwakeOnlyWhileClaudeNeedsIt() {
        #expect(ClaudePower.isActive([session("a", .working, ago: 7200)], now: now))
        #expect(ClaudePower.isActive([session("a", .waiting, ago: 60)], now: now))
        #expect(!ClaudePower.isActive([session("a", .waiting, ago: 3600)], now: now))
        #expect(!ClaudePower.isActive([session("a", .done), session("b", .idle)], now: now))
    }

    @Test func plansWhatToHold() {
        func plan(
            recent: Bool = false, expecting: Bool = false, keepAwake: Bool = true, onBattery: Bool = false,
            onMains: Bool = true
        ) -> ClaudePower.Plan {
            ClaudePower.plan(
                recent: recent, expecting: expecting, options: .init(keepAwake: keepAwake, onBattery: onBattery),
                onMains: onMains)
        }
        #expect(plan() == .init())
        #expect(plan(recent: true) == .init(holdDisplay: true))
        #expect(plan(recent: true, keepAwake: false) == .init())
        #expect(plan(recent: true, onMains: false) == .init())
        #expect(plan(recent: true, onBattery: true, onMains: false) == .init(holdDisplay: true))
        // Une reprise attend : le Mac reste éveillé, même sans écran allumé.
        #expect(plan(expecting: true, keepAwake: false) == .init(holdSystem: true))
        #expect(plan(expecting: true, onMains: false) == .init(blockedByBattery: true))
    }

    @Test func youAreAwayWheneverTheMacIsNotInUse() {
        #expect(!UserPresence.isAway(saver: false, locked: false, displayAsleep: false, idle: false))
        #expect(UserPresence.isAway(saver: true, locked: false, displayAsleep: false, idle: false))
        #expect(UserPresence.isAway(saver: false, locked: true, displayAsleep: false, idle: false))
        #expect(UserPresence.isAway(saver: false, locked: false, displayAsleep: true, idle: false))
        #expect(UserPresence.isAway(saver: false, locked: false, displayAsleep: false, idle: true))
    }

    @Test func readsTheScreenSaverDelay() {
        #expect(ClaudePower.saverDelay(nil) == 1200)
        #expect(ClaudePower.saverDelay(NSNumber(value: 300)) == 300)
        #expect(ClaudePower.saverDelay("600") == 600)
        #expect(ClaudePower.saverDelay(NSNumber(value: 0)) == nil)
    }

    @Test func startsTheScreenSaverThatTheAssertionBlocks() {
        func start(
            holding: Bool = true, idle: TimeInterval = 1300, delay: TimeInterval? = 1200, running: Bool = false,
            started: Bool = false
        ) -> Bool {
            ClaudePower.shouldStartSaver(
                holding: holding, idle: idle, delay: delay, saverRunning: running, alreadyStarted: started)
        }
        #expect(start())
        #expect(!start(holding: false))
        #expect(!start(idle: 600))
        #expect(!start(delay: nil))
        #expect(!start(running: true))
        #expect(!start(started: true))
    }
}

struct VPNTunnelKeyTests {
    @Test func readsTheInterfaceOfAStateKey() {
        #expect(VPNMonitor.interface(inKey: "State:/Network/Interface/utun8/IPv4") == "utun8")
        #expect(VPNMonitor.interface(inKey: "State:/Network/Interface/utun8") == nil)
    }
}

@MainActor struct ClaudeAwayTests {
    private let now = Date()

    private func session(_ id: String, _ state: ClaudeCodeSession.State, ago: TimeInterval = 0) -> ClaudeCodeSession {
        ClaudeCodeSession(id: id, cwd: "/tmp/\(id)", state: state, updatedAt: now.addingTimeInterval(-ago))
    }

    @Test func summarizesWhatHappenedWhileAway() {
        let events: [ClaudeAway.Event] = [
            .init(sessionID: "a", kind: .done, date: now.addingTimeInterval(-600)),
            .init(sessionID: "b", kind: .waiting, date: now.addingTimeInterval(-720)),
        ]
        let summary = ClaudeAway.summary(
            events: events, sessions: [session("a", .done), session("b", .waiting)], now: now)
        #expect(summary?.title == "Pendant ton absence : 1 terminée, 1 t'attend")
        #expect(summary?.lines == ["b t'attend depuis 12 min", "a a terminé"])
    }

    @Test func noSummaryWithoutEvents() {
        #expect(ClaudeAway.summary(events: [], sessions: [session("a", .working)], now: now) == nil)
    }

    @Test func phoneMessageSaysWhatClaudeNeeds() {
        var waiting = session("Notch", .waiting)
        waiting.detail = "Autoriser npm test ?"
        #expect(ClaudeAway.phoneMessage(.waiting, waiting) == ("Notch t'attend", "Autoriser npm test ?"))
    }

    @Test func phoneURLNeedsASafeTopic() {
        #expect(ClaudePhonePush.url(server: "https://ntfy.sh/", topic: "encoche-abc")?.absoluteString == "https://ntfy.sh/encoche-abc")
        #expect(ClaudePhonePush.url(server: "", topic: "x")?.absoluteString == "https://ntfy.sh/x")
        #expect(ClaudePhonePush.url(server: "https://ntfy.sh", topic: "") == nil)
        #expect(ClaudePhonePush.url(server: "https://ntfy.sh", topic: "a/b?c") == nil)
        #expect(ClaudePhonePush.randomTopic().count == 24)
    }

    @Test func sessionActivityKeepsTheLastDistinctActions() {
        var s = session("a", .working)
        for line in ["Lit a", "Lit a", "Lit b", "c", "d", "e", "f"] { s.logActivity(line) }
        #expect(s.activity == ["Lit b", "c", "d", "e", "f"])
    }

    @Test func mascotFallsAsleepOnceEverythingIsDone() {
        let done = [session("a", .done, ago: 300)]
        #expect(ClaudeScreenSaverContent.mood(done, workingMood: nil, celebrating: false, now: now) == .sleeping)
        #expect(ClaudeScreenSaverContent.mood(done, workingMood: nil, celebrating: true, now: now) == .celebrating)
        var failed = session("a", .done, ago: 10)
        failed.testsPassed = false
        #expect(ClaudeScreenSaverContent.mood([failed], workingMood: nil, celebrating: false, now: now) == .worried)
        #expect(ClaudeScreenSaverContent.mood([session("w", .waiting)], workingMood: .working, celebrating: false, now: now) == .waiting)
    }

    @Test func nightIsBetweenTenAndSeven() {
        let calendar = Calendar(identifier: .gregorian)
        func at(_ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: hour))! }
        #expect(ClaudeScreenSaverContent.isNight(at(23), calendar: calendar))
        #expect(ClaudeScreenSaverContent.isNight(at(3), calendar: calendar))
        #expect(!ClaudeScreenSaverContent.isNight(at(12), calendar: calendar))
    }
}

@MainActor
struct ExternalWidthTests {
    private func openHome(widthScale: CGFloat, screenWidth: CGFloat) -> CGFloat {
        let vm = NotchViewModel()
        vm.hasPhysicalNotch = false
        vm.notchSize = CGSize(width: 190, height: 24)
        vm.isOpen = true
        vm.screenWidth = screenWidth
        vm.openWidthScale = widthScale
        return vm.shapeSize(showsActivity: false, tab: .home).width
    }

    @Test func widensTheOpenNotch() {
        let normal = openHome(widthScale: 1, screenWidth: 2560)
        let wide = openHome(widthScale: 1.3, screenWidth: 2560)
        #expect(wide > normal * 1.25)
    }

    @Test func tallHomeOnlyGrowsTheHome() {
        let vm = NotchViewModel()
        vm.isOpen = true
        let home = vm.shapeSize(showsActivity: false, tab: .home)
        let shelf = vm.shapeSize(showsActivity: false, tab: .shelf)
        vm.homeHeight = .tall
        #expect(vm.homeTallHeight > 0)
        #expect(vm.shapeSize(showsActivity: false, tab: .home).height == home.height + vm.homeTallHeight)
        #expect(vm.shapeSize(showsActivity: false, tab: .home).width == home.width)
        #expect(vm.shapeSize(showsActivity: false, tab: .shelf) == shelf)
    }

    @Test func homeTakesTheSameShareOfTheScreenAsOnTheMac() {
        let mac = NotchViewModel()
        mac.isOpen = true
        mac.notchSize.height = 32
        let external = NotchViewModel()
        external.isOpen = true
        external.notchSize.height = 30
        external.screenHeight = 1080
        external.homeHeight = .likeMac
        let share = mac.shapeSize(showsActivity: false, tab: .home).height / 982
        let height = external.shapeSize(showsActivity: false, tab: .home).height
        #expect(abs(height / 1080 - share) < 0.001)
        // Écran plus petit que celui du Mac : jamais sous la hauteur ordinaire.
        external.screenHeight = 800
        #expect(external.homeTallHeight == 0)
    }

    @Test func staysInsideTheScreen() {
        #expect(openHome(widthScale: 1.5, screenWidth: 1000) <= 1000 - 2 * NotchViewModel.screenMargin + 0.5)
    }
}

/// Une autre app garde l'écran allumé (film, visio) : l'économiseur n'est pas lancé.
struct DisplayAssertionTests {
    @Test func ignoresOurOwnAssertionAndOtherKinds() {
        let display: [String: Any] = ["AssertType": "PreventUserIdleDisplaySleep", "AssertLevel": 255]
        let system: [String: Any] = ["AssertType": "PreventUserIdleSystemSleep", "AssertLevel": 255]
        #expect(ClaudePower.holdsDisplay([7: [system], 8: [display]], except: 1))
        #expect(!ClaudePower.holdsDisplay([7: [system], 8: [display]], except: 8))
        #expect(!ClaudePower.holdsDisplay([:], except: 1))
    }
}
