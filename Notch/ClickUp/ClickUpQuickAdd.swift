import Foundation

/// Tâche tapée dans le champ de l'encoche, par exemple « Relire la PR demain 14h !urgent #Mobile ».
struct ClickUpDraft: Equatable {
    var name: String
    /// `nil` : sans échéance.
    var due: Date?
    var hasTime: Bool
    /// 1 urgente, 2 haute, 3 normale, 4 basse.
    var priority: Int?
    /// Liste nommée par « #… » ; `nil` : la liste choisie à gauche du champ.
    var list: ClickUpList?
    /// Le texte d'un « #… » qui ne correspond à aucune liste.
    var unknownList: String?
    /// Le texte précise une date, une heure, une priorité ou une liste.
    var hasOptions: Bool

    /// « Demain 14:00 · Urgente · Mobile », pour l'aperçu sous le champ.
    func summary(now: Date, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if let due {
            let today = calendar.startOfDay(for: now)
            let dayStart = calendar.startOfDay(for: due)
            let days = calendar.dateComponents([.day], from: today, to: dayStart).day ?? 0
            let day =
                switch days {
                case 0: String(localized: "Aujourd'hui")
                case 1: String(localized: "Demain")
                case 2...6: due.formatted(.dateTime.weekday(.wide)).capitalized
                default: due.formatted(.dateTime.day().month(.abbreviated))
                }
            parts.append(hasTime ? "\(day) \(due.formatted(date: .omitted, time: .shortened))" : day)
        } else {
            parts.append(String(localized: "Sans échéance"))
        }
        if let priority { parts.append(ClickUpQuickAdd.priorityName(priority)) }
        if let list {
            parts.append(list.name)
        } else if let unknownList {
            parts.append(String(localized: "Liste « \(unknownList) » introuvable"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Lit la date, l'heure, la priorité et la liste glissées dans le nom d'une tâche.
enum ClickUpQuickAdd {
    static func priorityName(_ priority: Int) -> String {
        switch priority {
        case 1: String(localized: "Urgente", comment: "Priorité ClickUp")
        case 2: String(localized: "Haute", comment: "Priorité ClickUp")
        case 3: String(localized: "Normale", comment: "Priorité ClickUp")
        default: String(localized: "Basse", comment: "Priorité ClickUp")
        }
    }

    private static let priorities: [String: Int] = [
        "1": 1, "urgent": 1, "urgente": 1,
        "2": 2, "haute": 2, "high": 2,
        "3": 3, "normale": 3, "normal": 3,
        "4": 4, "basse": 4, "low": 4,
    ]

    private static let weekdays: [String: Int] = [
        "dimanche": 1, "lundi": 2, "mardi": 3, "mercredi": 4, "jeudi": 5, "vendredi": 6, "samedi": 7,
    ]

    /// Petits mots qui précèdent une date ou une heure (« pour demain », « à 14h ») et partent avec elle.
    private static let connectors: Set<String> = ["a", "pour", "le", "ce", "d'ici", "avant"]

    static func parse(
        _ text: String, now: Date = Date(), lists: [ClickUpList] = [], calendar: Calendar = .current
    ) -> ClickUpDraft {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var kept: [String] = []
        /// Le dernier mot gardé précède directement le mot en cours (pour retirer « pour », « à »…).
        var lastKeptIsPrevious = false
        var day: Date?
        var noDate = false
        var time: (hour: Int, minute: Int)?
        var priority: Int?
        var list: ClickUpList?
        var unknownList: String?
        let today = calendar.startOfDay(for: now)

        func dropConnector() {
            if lastKeptIsPrevious, let last = kept.last, connectors.contains(fold(last)) { kept.removeLast() }
        }

        var index = 0
        while index < words.count {
            let word = words[index]
            let folded = fold(word).trimmingCharacters(in: CharacterSet(charactersIn: ",.;"))
            var consumed = 1

            if word.hasPrefix("#"), word.count > 1 {
                let query = String(word.dropFirst())
                if let match = matchList(query, in: lists) {
                    list = match
                    unknownList = nil
                } else {
                    unknownList = query
                }
            } else if folded.hasPrefix("!"), let value = priorities[String(folded.dropFirst())] {
                priority = value
            } else if folded == "sans", index + 1 < words.count,
                ["date", "echeance"].contains(fold(words[index + 1]))
            {
                dropConnector()
                noDate = true
                consumed = 2
            } else if let parsed = parseTime(folded) {
                dropConnector()
                time = parsed
            } else if let offset = relativeDay(folded) {
                dropConnector()
                day = calendar.date(byAdding: .day, value: offset, to: today)
            } else if let weekday = weekdays[folded] {
                dropConnector()
                day = calendar.nextDate(after: today, matching: DateComponents(weekday: weekday), matchingPolicy: .nextTime)
            } else if let date = parseDayMonth(folded, today: today, calendar: calendar) {
                dropConnector()
                day = date
            } else if folded == "dans", index + 2 < words.count, let count = Int(words[index + 1]), (0...3650).contains(count),
                let unit = dayCount(fold(words[index + 2]))
            {
                dropConnector()
                day = calendar.date(byAdding: .day, value: count * unit, to: today)
                consumed = 3
            } else {
                kept.append(word)
                lastKeptIsPrevious = true
                index += 1
                continue
            }
            lastKeptIsPrevious = false
            index += consumed
        }

        let hasOptions = day != nil || noDate || time != nil || priority != nil || list != nil || unknownList != nil
        var due: Date?
        var hasTime = false
        if !noDate {
            // Sans date, la tâche est pour aujourd'hui (comme avant) ; à midi, la même journée
            // quel que soit le fuseau de l'équipe.
            let target = day ?? today
            if let time {
                due = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: target)
                hasTime = true
            } else {
                due = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: target)
            }
        }
        return ClickUpDraft(
            name: kept.joined(separator: " "), due: due, hasTime: hasTime, priority: priority, list: list,
            unknownList: unknownList, hasOptions: hasOptions)
    }

    /// Minuscules, sans accents, apostrophe droite.
    static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr"))
    }

    /// « 14h », « 14h30 », « 9:05 ».
    static func parseTime(_ word: String) -> (hour: Int, minute: Int)? {
        let separators = CharacterSet(charactersIn: "h:")
        guard let separator = word.rangeOfCharacter(from: separators) else { return nil }
        let hourText = word[..<separator.lowerBound]
        let minuteText = word[separator.upperBound...]
        guard (1...2).contains(hourText.count), let hour = Int(hourText), (0...23).contains(hour) else { return nil }
        if minuteText.isEmpty {
            // « 14: » n'est pas une heure ; « 14h » oui.
            return word[separator] == "h" ? (hour, 0) : nil
        }
        guard minuteText.count == 2, let minute = Int(minuteText), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    private static func relativeDay(_ word: String) -> Int? {
        switch word {
        case "aujourd'hui", "aujourdhui", "auj": 0
        case "demain": 1
        case "apres-demain", "apresdemain": 2
        default: nil
        }
    }

    private static func dayCount(_ unit: String) -> Int? {
        switch unit {
        case "jour", "jours", "j": 1
        case "semaine", "semaines", "sem": 7
        default: nil
        }
    }

    /// « 24/12 » ou « 24/12/2027 » ; sans année, la prochaine fois que ce jour revient.
    private static func parseDayMonth(_ word: String, today: Date, calendar: Calendar) -> Date? {
        let parts = word.split(separator: "/").map(String.init)
        guard (2...3).contains(parts.count), let day = Int(parts[0]), let month = Int(parts[1]),
            (1...31).contains(day), (1...12).contains(month)
        else { return nil }
        var components = DateComponents(month: month, day: day)
        if parts.count == 3 {
            guard var year = Int(parts[2]) else { return nil }
            if year < 100 { year += 2000 }
            components.year = year
            return calendar.date(from: components)
        }
        components.year = calendar.component(.year, from: today)
        guard let date = calendar.date(from: components) else { return nil }
        return date < today ? calendar.date(byAdding: .year, value: 1, to: date) : date
    }

    /// La liste dont le nom commence par le texte (espaces ignorés), sinon celle qui le contient.
    static func matchList(_ query: String, in lists: [ClickUpList]) -> ClickUpList? {
        let needle = fold(query).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        guard !needle.isEmpty else { return nil }
        func compact(_ name: String) -> String {
            fold(name).filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        }
        return lists.first { compact($0.name) == needle }
            ?? lists.first { compact($0.name).hasPrefix(needle) }
            ?? lists.first { compact($0.name).contains(needle) }
    }
}
