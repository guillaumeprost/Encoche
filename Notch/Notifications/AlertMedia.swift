import AVFoundation
import AppKit
import ImageIO
import Observation
import Speech
import SwiftUI

/// Photo, vidéo ou vocal joint à un message, lu sur le Mac là où WhatsApp ou Messages le garde.
struct AlertMedia: Hashable, Sendable {
    enum Kind: Sendable { case photo, video, voice }

    var kind: Kind
    var url: URL
    /// Durée en secondes (vidéo, vocal), si connue.
    var duration: TimeInterval?

    /// D'après le type MIME ou l'UTI d'une pièce jointe ; `nil` pour un autre fichier (PDF…).
    static func kind(mime: String?, uti: String?, isAudioMessage: Bool) -> Kind? {
        let mime = mime?.lowercased() ?? ""
        let uti = uti?.lowercased() ?? ""
        if isAudioMessage || mime.hasPrefix("audio/") || uti == "com.apple.coreaudio-format" { return .voice }
        if mime.hasPrefix("image/") || ["public.jpeg", "public.png", "public.heic", "public.heics"].contains(uti) {
            return .photo
        }
        if mime.hasPrefix("video/") || ["com.apple.quicktime-movie", "public.mpeg-4"].contains(uti) { return .video }
        return nil
    }

    /// Fichier présent et non vide : une pièce jointe pas encore téléchargée n'est pas montrée.
    static func make(kind: Kind?, path: String?, duration: TimeInterval? = nil) -> AlertMedia? {
        guard let kind, let path, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { return nil }
        return AlertMedia(kind: kind, url: url, duration: duration.flatMap { $0 > 0 ? $0 : nil })
    }

    /// « 0:29 », « 12:05 ».
    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Aperçus

/// Aperçus des photos et vidéos, réduits et gardés en mémoire.
@Observable
@MainActor
final class MediaThumbnails {
    static let shared = MediaThumbnails()

    private var images: [URL: NSImage] = [:]
    @ObservationIgnored private var pending: Set<URL> = []

    func image(for media: AlertMedia) -> NSImage? {
        if let image = images[media.url] { return image }
        guard pending.insert(media.url).inserted else { return nil }
        Task {
            if let image = await Self.load(media) { images[media.url] = NSImage(cgImage: image, size: .zero) }
        }
        return nil
    }

    private nonisolated static func load(_ media: AlertMedia) async -> CGImage? {
        if media.kind == .video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: media.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            return try? await generator.image(at: .zero).image
        }
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(media.url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 240,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
    }
}

/// Aperçu carré d'une photo ou d'une vidéo, à droite du message.
struct MediaThumbnailView: View {
    let media: AlertMedia
    var size: CGFloat = 44

    var body: some View {
        let image = MediaThumbnails.shared.image(for: media)
        let shape = RoundedRectangle(cornerRadius: size / 5, style: .continuous)
        Color.white.opacity(0.08)
            .frame(width: size, height: size)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .transition(.opacity)
                } else {
                    Image(systemName: media.kind == .video ? "video.fill" : "photo.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if media.kind == .video {
                    HStack(spacing: 2) {
                        Image(systemName: "play.fill").font(.system(size: 7, weight: .bold))
                        if let duration = media.duration {
                            Text(AlertMedia.format(duration)).font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
            .animation(.smooth(duration: 0.25), value: image != nil)
    }
}

// MARK: - Vocaux

/// Vocaux : lecture depuis l'encoche, et transcription faite sur le Mac (rien n'est envoyé).
@Observable
@MainActor
final class VoiceNotes {
    static let shared = VoiceNotes()

    /// Vocal en cours de lecture (ou en pause, `isPlaying` à `false`).
    private(set) var current: URL?
    private(set) var isPlaying = false
    /// Avancement de la lecture, de 0 à 1.
    private(set) var progress: Double = 0
    private(set) var transcripts: [URL: String] = [:]
    /// La lecture garde la notification affichée.
    @ObservationIgnored var onPlayingChange: ((Bool) -> Void)?
    @ObservationIgnored var isTranscriptionEnabled: () -> Bool = { true }

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var transcribing: Set<URL> = []

    /// Transcription déjà faite ; sinon la lance (la vue se met à jour quand elle arrive).
    func transcript(for url: URL) -> String? {
        if let text = transcripts[url] { return text }
        guard isTranscriptionEnabled(), transcribing.insert(url).inserted else { return nil }
        Task {
            if let text = await Self.transcribe(url), !text.isEmpty { transcripts[url] = text }
        }
        return nil
    }

    func toggle(_ url: URL) {
        if current == url, let player {
            if player.isPlaying { player.pause() } else { player.play() }
            setPlaying(player.isPlaying)
            return
        }
        stop()
        guard let player = try? AVAudioPlayer(contentsOf: url), player.play() else { return }
        self.player = player
        current = url
        progress = 0
        setPlaying(true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        current = nil
        progress = 0
        setPlaying(false)
    }

    private func tick() {
        guard let player else { return }
        progress = player.duration > 0 ? min(1, player.currentTime / player.duration) : 0
        if !player.isPlaying, isPlaying, player.currentTime == 0 || progress >= 0.99 { stop() }
    }

    private func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        onPlayingChange?(playing)
    }

    /// Transcription dans la langue du Mac (sinon en français), si son modèle est installé.
    private nonisolated static func transcribe(_ url: URL) async -> String? {
        guard SpeechTranscriber.isAvailable else { return nil }
        var found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
        if found == nil { found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "fr_FR")) }
        guard let locale = found,
            await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }),
            let file = try? AVAudioFile(forReading: url)
        else { return nil }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let text = transcriber.results.reduce("") { $0 + String($1.text.characters) }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let result = try await text
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }
}

/// Lecteur d'un vocal sous le message : lecture, avancement et durée.
struct VoiceNoteRow: View {
    let media: AlertMedia
    var tint: Color = .green

    var body: some View {
        let notes = VoiceNotes.shared
        let isCurrent = notes.current == media.url
        let playing = isCurrent && notes.isPlaying
        HStack(spacing: 8) {
            Button {
                notes.toggle(media.url)
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(tint.gradient))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(playing ? String(localized: "Mettre en pause") : String(localized: "Écouter"))

            WaveformBar(seed: media.url.lastPathComponent, progress: isCurrent ? notes.progress : 0, tint: tint)
                .frame(height: 18)

            if let duration = media.duration {
                Text(AlertMedia.format(isCurrent && notes.progress > 0 ? duration * (1 - notes.progress) : duration))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.55))
                    .contentTransition(.numericText(countsDown: true))
            }
        }
        .frame(height: 26)
        .animation(.linear(duration: 0.05), value: notes.progress)
    }
}

/// Barres d'onde (dessinées une fois pour toutes d'après le nom du fichier) qui se colorent à la lecture.
private struct WaveformBar: View {
    let seed: String
    let progress: Double
    let tint: Color

    var body: some View {
        let levels = Self.levels(seed)
        GeometryReader { geometry in
            let count = levels.count
            let step = geometry.size.width / CGFloat(count)
            HStack(alignment: .center, spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule()
                        .fill(Double(index) / Double(count) < progress ? AnyShapeStyle(tint) : AnyShapeStyle(.primary.opacity(0.3)))
                        .frame(width: max(1.5, step * 0.55), height: max(3, geometry.size.height * levels[index]))
                        .frame(width: step)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private static func levels(_ seed: String) -> [CGFloat] {
        var state = seed.unicodeScalars.reduce(UInt64(1_469_598_103_934_665_603)) { ($0 ^ UInt64($1.value)) &* 1_099_511_628_211 }
        return (0..<32).map { index in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = CGFloat((state >> 33) % 1000) / 1000
            let envelope = sin(CGFloat(index) / 31 * .pi) * 0.5 + 0.5
            return 0.25 + 0.75 * noise * envelope
        }
    }
}
