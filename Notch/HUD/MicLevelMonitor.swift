import AVFoundation
import Observation
import SwiftUI

/// Niveau du micro pendant une visio, pour voir dans l'encoche qu'on est bien entendu.
///
/// Le micro n'est écouté que tant qu'un vu-mètre est affiché (`subscribe` / `unsubscribe`),
/// et jamais quand il est coupé (le vu-mètre disparaît alors). Rien n'est enregistré.
@Observable
@MainActor
final class MicLevelMonitor {
    /// De 0 (silence) à 1 (voix forte).
    private(set) var level: Double = 0

    @ObservationIgnored var isEnabled: () -> Bool = { true }
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var subscribers = 0
    @ObservationIgnored private var configObserver: Any?

    func subscribe() {
        subscribers += 1
        if subscribers == 1 { start() }
    }

    func unsubscribe() {
        subscribers = max(subscribers - 1, 0)
        if subscribers == 0 { stop() }
    }

    private func start() {
        guard isEnabled(), engine == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            // Rappelé hors du fil principal : la fermeture ne doit pas hériter du MainActor.
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable [weak self] granted in
                guard granted else { return }
                Task { @MainActor in
                    guard let self, self.subscribers > 0 else { return }
                    self.start()
                }
            }
            return
        default:
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }
        // Appelé sur le fil audio : `@Sendable` empêche la fermeture d'hériter du MainActor
        // (Swift 6 arrêterait l'app en vérifiant l'isolation).
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable [weak self] buffer, _ in
            let level = Self.level(of: buffer)
            Task { @MainActor [weak self] in self?.update(level) }
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return
        }
        self.engine = engine
        // Changement de micro (AirPods branchés…) : on repart sur le nouvel appareil.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stop()
                if self.subscribers > 0 { self.start() }
            }
        }
    }

    private func stop() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        level = 0
    }

    /// Montée rapide, descente plus douce : le vu-mètre ne clignote pas entre deux syllabes.
    private func update(_ target: Double) {
        guard engine != nil else { return }
        level = target > level ? target : level * 0.75 + target * 0.25
    }

    /// Niveau RMS du premier canal, ramené de -50…-10 dB à 0…1.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        return normalized(decibels: 20 * log10(max(Double(rms), 1e-7)))
    }

    nonisolated static func normalized(decibels: Double) -> Double {
        min(max((decibels + 50) / 40, 0), 1)
    }
}

/// Trois barres qui montent avec la voix, comme dans Meet. Écoute le micro tant qu'elles sont affichées.
struct MicLevelBars: View {
    @Environment(MicLevelMonitor.self) private var mic
    var tint: Color = .green

    var body: some View {
        HStack(alignment: .center, spacing: 1.5) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(mic.level > 0.05 ? tint : Color.primary.opacity(0.35))
                    .frame(width: 2.5, height: height(for: index))
            }
        }
        .frame(height: 12)
        .animation(.easeOut(duration: 0.08), value: mic.level)
        .onAppear { mic.subscribe() }
        .onDisappear { mic.unsubscribe() }
        .accessibilityLabel("Niveau du micro")
    }

    /// La barre du milieu monte plus haut que les deux autres.
    private func height(for index: Int) -> CGFloat {
        let weight = index == 1 ? 1.0 : 0.65
        return 3 + 9 * CGFloat(mic.level * weight)
    }
}

/// Halo vert derrière l'icône de la visio (encoche repliée), qui grandit avec la voix.
struct MicLevelHalo: View {
    @Environment(MicLevelMonitor.self) private var mic

    var body: some View {
        Circle()
            .fill(Color.green.opacity(0.25 + 0.45 * mic.level))
            .frame(width: 18 + 8 * mic.level, height: 18 + 8 * mic.level)
            .blur(radius: 3)
            .opacity(mic.level > 0.05 ? 1 : 0)
            .animation(.easeOut(duration: 0.1), value: mic.level)
            .onAppear { mic.subscribe() }
            .onDisappear { mic.unsubscribe() }
    }
}
