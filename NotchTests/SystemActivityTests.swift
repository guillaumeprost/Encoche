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

struct LoadMonitorTests {
    @Test func measuresTheShareOfOneCore() {
        #expect(LoadMonitor.percent(cpuDelta: 10_000_000_000, elapsed: 10_000_000_000) == 100)
        #expect(LoadMonitor.percent(cpuDelta: 25_000_000_000, elapsed: 10_000_000_000) == 250)
        #expect(LoadMonitor.percent(cpuDelta: 1, elapsed: 0) == 0)
    }
}

struct MicLevelTests {
    @Test func mapsDecibelsToTheMeter() {
        #expect(MicLevelMonitor.normalized(decibels: -80) == 0)
        #expect(MicLevelMonitor.normalized(decibels: -30) == 0.5)
        #expect(MicLevelMonitor.normalized(decibels: 0) == 1)
    }
}
