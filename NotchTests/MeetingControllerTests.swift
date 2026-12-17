import Foundation
import Testing

@testable import Encoche

@MainActor
struct MeetingControllerTests {
    @Test func matchesMeetCameraButtonWithShortcutSuffix() {
        #expect(MeetingController.matchesMeetButton("Désactiver la caméra (⌘ + E)", labels: MeetingController.meetCameraLabels))
        #expect(MeetingController.matchesMeetButton("Turn on camera (ctrl + e)", labels: MeetingController.meetCameraLabels))
    }

    @Test func matchesMeetLeaveButtonWithCurlyApostrophe() {
        #expect(MeetingController.matchesMeetButton("Quitter l’appel", labels: MeetingController.meetLeaveLabels))
        #expect(MeetingController.matchesMeetButton("Leave call", labels: MeetingController.meetLeaveLabels))
    }

    @Test func ignoresUnrelatedButtons() {
        #expect(!MeetingController.matchesMeetButton("Désactiver le micro", labels: MeetingController.meetCameraLabels))
        #expect(!MeetingController.matchesMeetButton("", labels: MeetingController.meetLeaveLabels))
    }

    @Test func cameraButtonShowsTheCameraState() {
        let on = MeetingController.cameraButton(isOn: true, app: "Meet")
        #expect(on.symbol == "video.fill")
        #expect(on.help == "Couper la caméra (Meet)")
        let off = MeetingController.cameraButton(isOn: false, app: "Meet")
        #expect(off.symbol == "video.slash.fill")
        #expect(off.help == "Activer la caméra (Meet)")
    }

    @Test func shortPressTogglesLongPressIsPushToTalk() {
        #expect(!MeetingController.isPushToTalk(heldFor: 0.1))
        #expect(MeetingController.isPushToTalk(heldFor: 0.35))
        #expect(MeetingController.isPushToTalk(heldFor: 4))
    }

    @Test func currentMeetingPrefersVideoLinkThenLatestStart() {
        let now = Date()
        let early = now.addingTimeInterval(-3600)
        let late = now.addingTimeInterval(-600)
        #expect(
            CalendarController.pickCurrent([
                (start: early, hasLink: true, event: "visio"), (start: late, hasLink: false, event: "bloc"),
            ]) == "visio")
        #expect(
            CalendarController.pickCurrent([
                (start: early, hasLink: false, event: "ancien"), (start: late, hasLink: false, event: "récent"),
            ]) == "récent")
        #expect(CalendarController.pickCurrent([(start: Date, hasLink: Bool, event: String)]()) == nil)
    }

    @Test func recognizesCallWindowTitles() {
        #expect(MeetingController.isCallWindow("Réunion Zoom", titles: MeetingController.zoomWindowTitles))
        #expect(MeetingController.isCallWindow("Zoom Meeting 40-Minutes", titles: MeetingController.zoomWindowTitles))
        #expect(!MeetingController.isCallWindow("Zoom Workplace", titles: MeetingController.zoomWindowTitles))
        #expect(MeetingController.isCallWindow("Réunion avec Alice | Microsoft Teams", titles: MeetingController.teamsWindowTitles))
        #expect(!MeetingController.isCallWindow("Conversation | Microsoft Teams", titles: MeetingController.teamsWindowTitles))
    }

    @Test func meetCallTabsComeBeforeTheMeetHomePage() {
        #expect(MeetingController.isMeetCall("https://meet.google.com/abc-defg-hij?authuser=0"))
        #expect(!MeetingController.isMeetCall("https://meet.google.com/"))
        #expect(!MeetingController.isMeetCall("https://meet.google.com/landing"))
        #expect(!MeetingController.isMeetCall("https://www.google.com/"))
    }
}

@Test func findsTheIconDeclaredInAPage() {
    let html = """
        <head><link rel="stylesheet" href="/a.css"><link rel="shortcut icon" href="/s/icon.png?a=1&amp;b=2"></head>
        """
    #expect(Favicons.iconHref(in: html) == "/s/icon.png?a=1&b=2")
    #expect(Favicons.iconHref(in: "<link rel='apple-touch-icon' href='https://x.com/t.png'>") == "https://x.com/t.png")
    #expect(Favicons.iconHref(in: "<link rel=\"stylesheet\" href=\"/a.css\">") == nil)
    #expect(Favicons.displayName(of: "www.youtube.com") == "youtube.com")
}
