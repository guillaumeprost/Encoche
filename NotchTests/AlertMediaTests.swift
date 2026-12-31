import Foundation
import Testing

@testable import Encoche

/// Photos, vidéos et vocaux joints aux messages.
struct AlertMediaTests {
    @Test func kindFromAttachment() {
        #expect(AlertMedia.kind(mime: "image/heic", uti: nil, isAudioMessage: false) == .photo)
        #expect(AlertMedia.kind(mime: nil, uti: "public.png", isAudioMessage: false) == .photo)
        #expect(AlertMedia.kind(mime: "video/quicktime", uti: nil, isAudioMessage: false) == .video)
        #expect(AlertMedia.kind(mime: nil, uti: "com.apple.coreaudio-format", isAudioMessage: false) == .voice)
        #expect(AlertMedia.kind(mime: nil, uti: "dyn.xyz", isAudioMessage: true) == .voice)
        #expect(AlertMedia.kind(mime: "application/pdf", uti: "com.adobe.pdf", isAudioMessage: false) == nil)
    }

    @Test func missingOrEmptyFilesAreIgnored() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let empty = folder.appendingPathComponent("vide.opus")
        let full = folder.appendingPathComponent("vocal.opus")
        try Data().write(to: empty)
        try Data([1, 2, 3]).write(to: full)
        #expect(AlertMedia.make(kind: .voice, path: empty.path) == nil)
        #expect(AlertMedia.make(kind: .voice, path: folder.appendingPathComponent("absent").path) == nil)
        #expect(AlertMedia.make(kind: nil, path: full.path) == nil)
        let media = try #require(AlertMedia.make(kind: .voice, path: full.path, duration: 29))
        #expect(media.duration == 29)
        #expect(AlertMedia.make(kind: .voice, path: full.path, duration: 0)?.duration == nil)
    }

    @Test func whatsAppMediaTypes() {
        #expect(WhatsApp.media(type: "0", path: "x", duration: nil) == nil)
        #expect(WhatsApp.media(type: "3", path: nil, duration: "12") == nil)
    }

    @Test func durations() {
        #expect(AlertMedia.format(29.4) == "0:29")
        #expect(AlertMedia.format(725) == "12:05")
        #expect(AlertMedia.format(-3) == "0:00")
    }
}
