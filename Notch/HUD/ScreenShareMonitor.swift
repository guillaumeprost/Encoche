import Foundation
import Observation

/// Écran partagé ou enregistré par une autre app (visio, enregistrement, capture vidéo) :
/// les notifications de l'encoche masquent alors leur contenu.
///
/// macOS ne publie pas d'API pour le savoir. SkyLight (le serveur de fenêtres) répond à
/// `SLSIsScreenWatcherPresent`, que les apps de visio et ScreenCaptureKit allument. Symbole
/// introuvable après une mise à jour : rien n'est masqué, et le diagnostic (`SystemHealth`) le signale.
@Observable
@MainActor
final class ScreenShareMonitor {
    private(set) var isSharing = false

    @ObservationIgnored var onChange: (@MainActor (Bool) -> Void)?
    @ObservationIgnored private var timer: Timer?

    private typealias WatcherPresent = @convention(c) () -> Bool
    @ObservationIgnored private let watcherPresent: WatcherPresent?

    init() {
        watcherPresent = Self.loadSymbol()
        guard watcherPresent != nil else { return }
        refresh()
        // Lecture très légère : une fois toutes les 2 s suffit pour masquer avant la notification suivante.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        let sharing = watcherPresent?() ?? false
        guard sharing != isSharing else { return }
        isSharing = sharing
        onChange?(sharing)
    }

    private static func loadSymbol() -> WatcherPresent? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else {
            return nil
        }
        for name in ["SLSIsScreenWatcherPresent", "CGSIsScreenWatcherPresent"] {
            if let symbol = dlsym(handle, name) { return unsafeBitCast(symbol, to: WatcherPresent.self) }
        }
        return nil
    }
}
