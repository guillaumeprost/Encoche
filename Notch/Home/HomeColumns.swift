import Foundation

/// Une colonne de l'Accueil.
enum HomeColumn: String, CaseIterable, Identifiable {
    case music, calendar, stack

    var id: String { rawValue }

    var label: String {
        switch self {
        case .music: String(localized: "Musique")
        case .calendar: String(localized: "Calendrier")
        case .stack: String(localized: "À suivre et messages")
        }
    }

    /// Quand la montrer (la pile « À suivre », elle, est toujours là).
    enum Visibility: String, CaseIterable, Identifiable {
        case automatic, always, never

        var id: String { rawValue }

        var label: String {
            switch self {
            case .automatic: String(localized: "App ouverte")
            case .always: String(localized: "Toujours")
            case .never: String(localized: "Jamais")
            }
        }

        func shows(appIsOpen: Bool) -> Bool {
            switch self {
            case .automatic: appIsOpen
            case .always: true
            case .never: false
            }
        }
    }

    /// Ordre enregistré, sans doublon ni inconnue ; une colonne absente va à la fin.
    static func order(from saved: [String]) -> [HomeColumn] {
        var order: [HomeColumn] = []
        for column in saved.compactMap(HomeColumn.init) + allCases where !order.contains(column) { order.append(column) }
        return order
    }
}

/// Les deux onglets de la colonne « À suivre ».
enum HomePane: String, CaseIterable, Identifiable {
    case stack, messages

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stack: String(localized: "À suivre")
        case .messages: String(localized: "Messages")
        }
    }
}

/// Colonnes de l'Accueil, et la largeur qu'elles occupent. La pile « À suivre » (messages, réunion,
/// Claude, PR, rappels, ClickUp) est toujours là.
struct HomeColumns: Equatable {
    var music = true
    var calendar = true
    var claudeField = true
    /// Des raccourcis favoris à côté du champ Claude.
    var shortcuts = false
    var order = HomeColumn.allCases

    static let musicWidth: CGFloat = 310
    static let calendarWidth: CGFloat = 210
    static let stackWidth: CGFloat = 300
    /// Séparateur et espaces de part et d'autre.
    static let separatorWidth: CGFloat = 41

    /// Colonnes affichées, dans l'ordre choisi.
    var visible: [HomeColumn] {
        order.filter { column in
            switch column {
            case .music: music
            case .calendar: calendar
            case .stack: true
            }
        }
    }

    /// Rangée sous les colonnes : champ Claude et raccourcis favoris.
    var hasBottomRow: Bool { claudeField || shortcuts }

    /// Largeur du contenu : colonnes et séparateurs.
    var contentWidth: CGFloat {
        var width = Self.stackWidth
        if music { width += Self.musicWidth + Self.separatorWidth }
        if calendar { width += Self.calendarWidth + Self.separatorWidth }
        return width
    }
}
