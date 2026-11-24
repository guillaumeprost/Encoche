import Foundation
import Testing

@testable import Encoche

struct TrackChangeTests {
    private func track(_ title: String, by artist: String = "Daft Punk", album: String = "Discovery") -> MusicController.Track {
        MusicController.Track(title: title, artist: artist, album: album, duration: 200)
    }

    @Test func announcesANewSong() {
        #expect(MusicController.isNewSong(track("Aerodynamic"), after: track("One More Time")))
        #expect(MusicController.isNewSong(track("Intro", by: "The xx"), after: track("Intro")))
    }

    @Test func staysQuietOtherwise() {
        // Premier morceau connu (lancement de l'app, reprise après arrêt).
        #expect(!MusicController.isNewSong(track("One More Time"), after: nil))
        // Même titre : pause, reprise, album ou durée mis à jour.
        #expect(!MusicController.isNewSong(track("One More Time", album: "Alive"), after: track("One More Time")))
        // Titre vide pendant un chargement.
        #expect(!MusicController.isNewSong(track(""), after: track("One More Time")))
    }
}

struct MotionArtworkTests {
    @Test func findsTheSquareVideoInTheAlbumPage() {
        let page = """
            "videoArtwork":{"dictionary":{"motionDetailSquare":{"previewFrame":{"bgColor":"1f1c1c","width":3840},\
            "video":"https:\\u002F\\u002Fmvod.itunes.apple.com\\u002Fa\\u002FP1_default.m3u8"}}},\
            "tallVideoArtwork":{"dictionary":{"motionDetailTall":{"video":"https://mvod.itunes.apple.com/b/P2_default.m3u8"}}}
            """
        #expect(
            MusicExtras.motionArtworkURL(inAlbumPage: page)?.absoluteString == "https://mvod.itunes.apple.com/a/P1_default.m3u8")
    }

    @Test func noVideoWithoutMotionArtwork() {
        #expect(MusicExtras.motionArtworkURL(inAlbumPage: #"{"artwork":{"url":"https://is1-ssl.mzstatic.com/x.jpg"}}"#) == nil)
    }
}

struct ActivityTabTests {
    @Test func activitiesOpenTheirTab() {
        #expect(LiveActivity.music.tab == .music)
        #expect(LiveActivity.claudeWaiting.tab == .claude)
        #expect(LiveActivity.claudeWorking.tab == .claude)
        #expect(LiveActivity.meeting.tab == .calendar)
        #expect(LiveActivity.timer.tab == .home)
    }
}

@MainActor
struct KaraokeLayoutTests {
    @Test func karaokeAddsALineUnderTheActivity() {
        let vm = NotchViewModel()
        let activity = vm.shapeSize(showsActivity: true, tab: .home)
        vm.showsLiveLine = true
        let karaoke = vm.shapeSize(showsActivity: true, tab: .home)
        #expect(abs(karaoke.height - activity.height - NotchViewModel.liveLineHeight) < 0.01)
        #expect(karaoke.width > activity.width)
        // Une notification passe devant.
        vm.showsAlert = true
        #expect(vm.shapeSize(showsActivity: true, tab: .home).height != karaoke.height)
    }
}

struct KaraokeLyricsTests {
    @Test func sameSongIgnoresDurationAndAlbum() {
        let a = MusicController.Track(title: "Mentir au psy", artist: "BEN plg", album: "L'histoire sans fin", duration: 181)
        let b = MusicController.Track(title: "Mentir au psy", artist: "BEN plg", album: "Mentir au psy - Single", duration: 181.4)
        #expect(MusicExtras.sameSong(a, b))
        #expect(!MusicExtras.sameSong(a, MusicController.Track(title: "Paiement refusé", artist: "BEN plg", album: "", duration: 0)))
        #expect(!MusicExtras.sameSong(a, nil))
    }
}

struct BluetoothAudioTests {
    @Test func readsTheAddressInTheAudioDeviceUID() {
        #expect(BluetoothMonitor.address(inUID: "1C-77-54-6F-6B-3C:output") == "1C:77:54:6F:6B:3C")
        #expect(BluetoothMonitor.address(inUID: "BuiltInSpeakerDevice") == nil)
    }

    @Test func ignoresDevicesThatReconnectInTheBackground() {
        #expect(BluetoothMonitor.isBackgroundDevice("Apple Watch de Guillaume"))
        #expect(BluetoothMonitor.isBackgroundDevice("iPhone de Guillaume"))
        #expect(!BluetoothMonitor.isBackgroundDevice("AirPods de Guy"))
        #expect(!BluetoothMonitor.isBackgroundDevice("Guy's Magic mouse 1"))
    }

    @Test func readsEachBudAndTheCaseFromTheSystemReport() {
        let json = """
            {"SPBluetoothDataType": [{"device_connected": [
              {"AirPods de Guy": {"device_address": "1C:77:54:6F:6B:3C", "device_batteryLevelCase": "71 %",
                "device_batteryLevelLeft": "93 %", "device_batteryLevelRight": "88 %"}},
              {"Clavier": {"device_address": "AA:BB:CC:DD:EE:FF", "device_batteryLevelMain": "40%"}}
            ]}]}
            """
        let data = Data(json.utf8)
        let buds = BluetoothMonitor.parseBattery(data, address: "1c-77-54-6f-6b-3c")
        #expect(buds == BluetoothMonitor.BatteryLevels(left: 93, right: 88, case: 71, main: nil))
        #expect(buds?.lowest == 88)
        let keyboard = BluetoothMonitor.parseBattery(data, address: "AA:BB:CC:DD:EE:FF")
        #expect(keyboard?.lowest == 40)
        #expect(keyboard?.hasBuds == false)
        #expect(BluetoothMonitor.parseBattery(data, address: "00:00:00:00:00:00") == nil)
    }

    @Test func announcesEachLowBatteryThresholdOnce() {
        #expect(BluetoothMonitor.lowBatteryThreshold(level: 50, alreadyAlerted: nil) == nil)
        #expect(BluetoothMonitor.lowBatteryThreshold(level: 19, alreadyAlerted: nil) == 20)
        #expect(BluetoothMonitor.lowBatteryThreshold(level: 15, alreadyAlerted: 20) == nil)
        #expect(BluetoothMonitor.lowBatteryThreshold(level: 9, alreadyAlerted: 20) == 10)
        #expect(BluetoothMonitor.lowBatteryThreshold(level: 5, alreadyAlerted: 10) == nil)
        // Déjà sous 10 % à la connexion : une seule alerte, au seuil le plus bas.
        #expect(BluetoothMonitor.lowBatteryThreshold(level: 8, alreadyAlerted: nil) == 10)
    }
}

@MainActor
struct TopBarWidthTests {
    @Test func openNotchFitsTheTopBar() {
        let vm = NotchViewModel()
        vm.isOpen = true
        vm.topBarWidth = 500
        let narrow = vm.shapeSize(showsActivity: false, tab: .music).width
        vm.topBarWidth = 900
        let wide = vm.shapeSize(showsActivity: false, tab: .music).width
        #expect(wide > narrow)
        #expect(wide >= 900 + 2 * NotchViewModel.topBarPadding)
    }

    @Test func openNotchNeverExceedsTheScreen() {
        let vm = NotchViewModel()
        vm.isOpen = true
        vm.screenWidth = 800
        vm.topBarWidth = 1200
        #expect(vm.shapeSize(showsActivity: false, tab: .home).width <= 800 - 2 * NotchViewModel.screenMargin)
    }
}
