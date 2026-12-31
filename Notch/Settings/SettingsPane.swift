import Observation
import SwiftUI

/// Panneaux de la fenêtre de réglages, dans l'ordre de la barre latérale.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, tabs, home, activities, notifications, lockScreen
    case messages, music, calls, focusGuard, connections
    case claude, away
    case permissions, about

    var id: String { rawValue }

    /// Groupes de la barre latérale.
    struct Group: Identifiable {
        let id: String
        /// Titre du groupe ; `nil` pour le premier.
        let title: String?
        let panes: [SettingsPane]
    }

    static var groups: [Group] {
        [
            Group(id: "notch", title: nil, panes: [.general, .tabs, .home, .activities, .notifications, .lockScreen]),
            Group(id: "apps", title: String(localized: "Apps"), panes: [.messages, .music, .calls, .focusGuard, .connections]),
            Group(id: "claude", title: String(localized: "Claude"), panes: [.claude, .away]),
            Group(id: "app", title: String(localized: "Encoche"), panes: [.permissions, .about]),
        ]
    }

    var title: String {
        switch self {
        case .general: String(localized: "Général")
        case .tabs: String(localized: "Onglets")
        case .home: String(localized: "Accueil")
        case .activities: String(localized: "Activités en direct")
        case .notifications: String(localized: "Notifications")
        case .lockScreen: String(localized: "Écran de verrouillage")
        case .messages: String(localized: "WhatsApp et Messages")
        case .music: String(localized: "Musique et vidéo")
        case .calls: String(localized: "Visio")
        case .focusGuard: String(localized: "Anti-distraction")
        case .connections: String(localized: "ClickUp et Sentry")
        case .claude: String(localized: "Claude Code")
        case .away: String(localized: "En ton absence")
        case .permissions: String(localized: "Autorisations")
        case .about: String(localized: "À propos")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .tabs: "square.grid.2x2.fill"
        case .home: "house.fill"
        case .activities: "waveform"
        case .notifications: "bell.badge.fill"
        case .lockScreen: "lock.fill"
        case .messages: "message.fill"
        case .music: "music.note"
        case .calls: "video.fill"
        case .focusGuard: "eye.slash.fill"
        case .connections: "link"
        case .claude: "sparkles"
        case .away: "moon.fill"
        case .permissions: "checkmark.shield.fill"
        case .about: "info"
        }
    }

    var color: Color {
        switch self {
        case .general, .about: .gray
        case .tabs: .cyan
        case .home, .connections: .blue
        case .activities, .claude: .orange
        case .notifications: .red
        case .lockScreen, .away: .indigo
        case .messages, .calls: .green
        case .music: .pink
        case .focusGuard: .purple
        case .permissions: .teal
        }
    }
}

/// Panneau affiché, et état de l'Accessibilité, partagés par toute la fenêtre.
@Observable
@MainActor
final class SettingsNavigation {
    var pane: SettingsPane = .general
    /// macOS ne prévient pas quand cette autorisation change : `SettingsView` la relit.
    var accessibilityGranted = AXIsProcessTrusted()
}
