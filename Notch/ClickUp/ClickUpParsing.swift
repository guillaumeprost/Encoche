import SwiftUI

/// Lecture des réponses de ClickUp et tri des tâches : sans réseau ni état, testé à part.
extension ClickUpController {
    nonisolated static func makeTask(_ json: [String: Any]) -> ClickUpTask? {
        guard let id = json["id"] as? String, let name = json["name"] as? String else { return nil }
        let status = json["status"] as? [String: Any]
        let list = json["list"] as? [String: Any]
        let priority = (json["priority"] as? [String: Any])?["id"] as? String
        func date(_ key: String) -> Date? {
            (json[key] as? String).flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        }
        return ClickUpTask(
            id: id,
            name: name.isEmpty ? String(localized: "Sans titre") : name,
            status: status?["status"] as? String ?? "",
            statusType: status?["type"] as? String ?? "open",
            statusColor: Color(hex: status?["color"] as? String) ?? .gray,
            due: date("due_date"),
            hasTime: json["due_date_time"] as? Bool ?? false,
            priority: priority.flatMap(Int.init),
            listID: list?["id"] as? String ?? "",
            listName: list?["name"] as? String ?? "",
            updated: date("date_updated"),
            teamID: json["team_id"] as? String ?? ""
        )
    }

    /// Les statuts d'une liste, dans leur ordre chez ClickUp.
    nonisolated static func makeStatuses(_ json: [[String: Any]]) -> [ClickUpListStatus] {
        func order(_ item: [String: Any]) -> Int {
            (item["orderindex"] as? Int) ?? (item["orderindex"] as? String).flatMap(Int.init) ?? 0
        }
        return json.sorted { order($0) < order($1) }.compactMap { item in
            guard let name = item["status"] as? String else { return nil }
            return ClickUpListStatus(
                name: name, type: item["type"] as? String ?? "custom", hex: item["color"] as? String)
        }
    }

    /// Le chrono en cours renvoyé par ClickUp (`nil` s'il n'y en a pas).
    nonisolated static func makeTracking(_ json: [String: Any]?, team: String) -> ClickUpTracking? {
        guard let json, let task = json["task"] as? [String: Any], let id = task["id"] as? String else { return nil }
        let start = (json["start"] as? String).flatMap(Double.init) ?? (json["start"] as? Double)
        return ClickUpTracking(
            taskID: id, taskName: task["name"] as? String ?? String(localized: "Tâche"), teamID: team,
            start: start.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date())
    }

    /// Un commentaire ; il me mentionne s'il contient une étiquette à mon nom.
    nonisolated static func makeComment(_ json: [String: Any], me: Int?) -> ClickUpComment? {
        guard let id = (json["id"] as? String) ?? (json["id"] as? Int).map(String.init) else { return nil }
        let user = json["user"] as? [String: Any]
        let text = (json["comment_text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let parts = json["comment"] as? [[String: Any]] ?? []
        let mentions = parts.contains { part in
            guard part["type"] as? String == "tag", let me else { return false }
            return ((part["user"] as? [String: Any])?["id"] as? Int) == me
        }
        return ClickUpComment(
            id: id, text: text,
            author: user?["username"] as? String ?? user?["email"] as? String ?? String(localized: "Quelqu'un"),
            authorID: user?["id"] as? Int,
            date: (json["date"] as? String).flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) },
            mentionsMe: mentions)
    }

    /// Les membres des espaces de travail (identifiant → nom).
    nonisolated static func makeMembers(_ teams: [[String: Any]]) -> [Int: String] {
        var result: [Int: String] = [:]
        for team in teams {
            for member in team["members"] as? [[String: Any]] ?? [] {
                guard let user = member["user"] as? [String: Any], let id = user["id"] as? Int else { continue }
                result[id] = user["username"] as? String ?? user["email"] as? String ?? result[id]
            }
        }
        return result
    }

    /// Les sous-tâches de la réponse de Claude : une par ligne, sans puces ni numéros.
    nonisolated static func subtaskLines(_ answer: String) -> [String] {
        let bullets = CharacterSet(charactersIn: "-*•–·").union(.whitespaces)
        return answer.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = String(raw).trimmingCharacters(in: bullets)
            // « 1. », « 2) »
            if let range = line.range(of: #"^\d+[.)]\s*"#, options: .regularExpression) { line.removeSubrange(range) }
            line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.count <= 120, !line.hasSuffix(":") else { return nil }
            return line
        }.prefix(10).map { $0 }
    }

    /// Le message d'erreur d'une réponse de ClickUp (« err », ou « message » en v3).
    nonisolated static func errorMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let message = json["err"] as? String ?? json["message"] as? String ?? json["error"] as? String
        return message?.isEmpty == false ? message : nil
    }

    /// Du jour, en retard, ou en cours : sans échéance, un statut intermédiaire choisi
    /// (tous sans choix).
    nonisolated static func isRelevant(_ task: ClickUpTask, now: Date, activeStatuses: Set<String>? = nil) -> Bool {
        if task.statusType == "done" || task.statusType == "closed" { return false }
        if let due = task.due,
            let dayEnd = Calendar.current.date(
                byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)), due < dayEnd
        {
            return true
        }
        guard task.isInProgress else { return false }
        return activeStatuses?.contains(task.status.lowercased()) ?? true
    }

    /// Le statut « terminé » d'une liste : de type « closed », sinon « done ».
    nonisolated static func doneStatus(in statuses: [[String: Any]]) -> String? {
        for type in ["closed", "done"] {
            if let status = statuses.first(where: { $0["type"] as? String == type })?["status"] as? String {
                return status
            }
        }
        return nil
    }

    /// En retard d'abord, puis la journée (sans heure, puis par heure), puis en cours sans échéance ;
    /// à égalité, la plus prioritaire.
    nonisolated static func order(
        _ a: ClickUpTask, _ b: ClickUpTask,
        today: Date = Calendar.current.startOfDay(for: Date())
    ) -> Bool {
        func rank(_ task: ClickUpTask) -> Int {
            guard let due = task.due else { return 3 }
            if due < today { return 0 }
            return task.hasTime ? 2 : 1
        }
        let (ra, rb) = (rank(a), rank(b))
        if ra != rb { return ra < rb }
        if let da = a.due, let db = b.due, da != db { return da < db }
        return (a.priority ?? 5) < (b.priority ?? 5)
    }
}
