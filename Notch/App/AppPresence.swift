import AppKit
import Observation

/// Onglets et colonnes de l'Accueil liés à une app : affichés seulement quand l'app est
/// ouverte (ou, pour la musique et Claude, quand il se passe quelque chose).
@Observable
@MainActor
final class AppPresence {
    static let calendar = "com.apple.iCal"
    static let reminders = "com.apple.reminders"
    static let music = "com.apple.Music"
    static let spotify = "com.spotify.client"
    static let claude = "com.anthropic.claudefordesktop"
    private static let watched: Set<String> = [calendar, reminders, music, spotify, claude]

    private(set) var running: Set<String> = []

    @ObservationIgnored private let musicController: MusicController
    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    @ObservationIgnored private let clickUp: ClickUpController

    init(music: MusicController, claudeCode: ClaudeCodeMonitor, clickUp: ClickUpController) {
        musicController = music
        self.claudeCode = claudeCode
        self.clickUp = clickUp
        running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)).intersection(Self.watched)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                let launched = name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated {
                    guard let self, let bundleID, Self.watched.contains(bundleID) else { return }
                    if launched { self.running.insert(bundleID) } else { self.running.remove(bundleID) }
                }
            }
        }
    }

    /// Musique ou Spotify ouverts, ou un morceau (vidéo du navigateur…) en cours.
    var showsMusic: Bool {
        running.contains(Self.music) || running.contains(Self.spotify) || musicController.track != nil
    }

    var showsCalendar: Bool { running.contains(Self.calendar) }
    var showsReminders: Bool { running.contains(Self.reminders) }
    /// L'app Claude ouverte, ou une session Claude Code en cours.
    var showsClaude: Bool { running.contains(Self.claude) || !claudeCode.sessions.isEmpty }
    var showsClickUp: Bool { clickUp.isActive }

    func isVisible(_ tab: NotchTab) -> Bool {
        switch tab {
        case .music: showsMusic
        case .calendar: showsCalendar
        case .reminders: showsReminders
        case .claude: showsClaude
        case .clickUp: showsClickUp
        case .home, .house, .shelf, .clipboard, .notifications: true
        }
    }

    /// Colonnes de l'Accueil à afficher.
    var homeColumns: HomeColumns {
        HomeColumns(
            music: showsMusic, calendar: showsCalendar, reminders: showsReminders,
            clickUp: showsClickUp && clickUp.hasToken, claudeField: showsClaude)
    }
}

/// Colonnes de l'Accueil, et la largeur qu'elles occupent.
struct HomeColumns: Equatable {
    var music = true
    var calendar = true
    var reminders = true
    var clickUp = false
    var claudeField = true

    static let musicWidth: CGFloat = 310
    static let calendarWidth: CGFloat = 210
    static let remindersWidth: CGFloat = 140
    static let clickUpWidth: CGFloat = 180
    /// Séparateur et espaces de part et d'autre.
    static let separatorWidth: CGFloat = 41

    var isEmpty: Bool { !music && !calendar && !reminders && !clickUp }

    /// Largeur du contenu : colonnes et séparateurs.
    var contentWidth: CGFloat {
        let widths = [
            music ? Self.musicWidth : nil, calendar ? Self.calendarWidth : nil,
            reminders ? Self.remindersWidth : nil, clickUp ? Self.clickUpWidth : nil,
        ].compactMap { $0 }
        return widths.reduce(0, +) + CGFloat(max(widths.count - 1, 0)) * Self.separatorWidth
    }
}
