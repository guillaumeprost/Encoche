/// Mode visio : pendant un appel, la musique se met en pause et les notifications de macOS
/// vont dans l'historique sans s'afficher. Tout revient comme avant à la fin de l'appel.
@MainActor
final class CallMode {
    private let music: MusicController
    private let calendar: CalendarController
    private let isEnabled: () -> Bool
    /// La musique a été mise en pause par le mode visio : on la relance à la fin.
    private var pausedMusic = false

    /// Le mode visio est en marche (les notifications de macOS restent discrètes).
    var isActive: Bool { inCall && isEnabled() }
    private var inCall = false

    init(music: MusicController, calendar: CalendarController, isEnabled: @escaping () -> Bool) {
        self.music = music
        self.calendar = calendar
        self.isEnabled = isEnabled
    }

    func callStarted() {
        calendar.refreshCurrentMeeting()
        guard isEnabled() else { return }
        inCall = true
        if music.isPlaying {
            music.playPause()
            pausedMusic = true
        }
    }

    func callEnded() {
        inCall = false
        // Relancée seulement si personne ne l'a reprise ou changée entre-temps.
        if pausedMusic, !music.isPlaying { music.playPause() }
        pausedMusic = false
    }
}
