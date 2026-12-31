import SwiftUI

/// Tâche ClickUp qui m'est assignée : en retard, pour aujourd'hui, ou en cours.
struct ClickUpTask: Identifiable, Equatable {
    let id: String
    let name: String
    var status: String
    /// Type du statut chez ClickUp : « open » (à faire), « custom » (en cours), « done », « closed ».
    var statusType: String
    var statusColor: Color
    /// Échéance ; sans heure quand la tâche est pour la journée.
    var due: Date?
    var hasTime: Bool
    /// 1 urgente, 2 haute, 3 normale, 4 basse.
    let priority: Int?
    let listID: String
    let listName: String
    /// Dernière modification (commentaire, statut, champ…), pour la section Activité.
    var updated: Date? = nil
    /// Espace de travail de la tâche (pour le suivi du temps).
    var teamID: String = ""
    var isCompleted = false
    /// Statut d'avant la coche, rendu si on la décoche.
    var statusBeforeCompletion: String?

    var isInProgress: Bool { statusType == "custom" }

    /// Échéance un jour passé : rangée dans le groupe « En retard ».
    func isLate(now: Date) -> Bool {
        guard let due else { return false }
        return due < Calendar.current.startOfDay(for: now)
    }

    /// En retard : un jour passé, ou une heure passée aujourd'hui.
    func isOverdue(now: Date) -> Bool {
        guard let due, !isCompleted else { return false }
        return hasTime ? due < now : due < Calendar.current.startOfDay(for: now)
    }

    var priorityColor: Color? {
        switch priority {
        case 1: .red
        case 2: .orange
        default: nil
        }
    }
}

/// Un statut intermédiaire (type « custom ») de mes tâches, proposé dans le choix des statuts « en cours ».
struct ClickUpStatus: Identifiable, Hashable {
    let name: String
    let color: Color
    var id: String { name.lowercased() }
}

/// Liste ClickUp où créer une tâche.
struct ClickUpList: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    /// Espace (et dossier) de la liste, pour s'y retrouver dans le menu.
    let path: String
}

/// Un statut d'une liste, proposé au clic droit pour changer celui d'une tâche.
struct ClickUpListStatus: Identifiable, Hashable, Codable {
    let name: String
    /// « open », « custom », « done » ou « closed ».
    let type: String
    /// « #rrggbb ».
    let hex: String?
    var color: Color { Color(hex: hex) ?? .gray }
    var id: String { name.lowercased() }
    var isDone: Bool { type == "done" || type == "closed" }
}

/// Un commentaire d'une de mes tâches, montré dans la section Activité.
struct ClickUpComment: Identifiable, Equatable {
    let id: String
    let text: String
    let author: String
    let authorID: Int?
    let date: Date?
    /// Le commentaire me mentionne (@moi).
    var mentionsMe = false
}

/// Le chrono ClickUp en cours (lancé depuis l'encoche ou dans ClickUp).
struct ClickUpTracking: Equatable {
    let taskID: String
    let taskName: String
    let teamID: String
    let start: Date
    /// Lancé avec un Pomodoro : il s'arrête avec lui.
    var withTimer = false
}

/// Message passager en haut de l'onglet : une action refusée par ClickUp, ou une confirmation.
struct ClickUpNotice: Equatable {
    let text: String
    let isError: Bool
}

/// Sous-tâches proposées par Claude pour découper une tâche.
struct ClickUpBreakdown: Equatable {
    enum Phase: Equatable {
        case loading, ready, creating
        case failed(String)
    }
    let task: ClickUpTask
    var phase: Phase = .loading
    var items: [String] = []
    var selected: Set<Int> = []
}

enum ClickUpError: Error, Equatable {
    case unauthorized, noDoneStatus
    /// Refus de ClickUp, avec son message.
    case api(String)
}

extension Color {
    /// Couleur « #rrggbb » (celle des statuts ClickUp).
    init?(hex: String?) {
        guard var hex else { return nil }
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
