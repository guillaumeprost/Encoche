import Foundation

/// Lecture des données envoyées par les hooks et des transcriptions de Claude Code.
extension ClaudeCodeMonitor {
    /// Une question d'« AskUserQuestion » et ses choix.
    struct Question: Equatable, Sendable {
        let text: String
        let options: [String]
        /// Plusieurs réponses possibles.
        var allowsMultiple = false
    }

    /// Les questions d'« AskUserQuestion » (vide si l'une d'elles n'a pas de choix à proposer).
    nonisolated static func questions(in input: [String: Any]) -> [Question] {
        let list = input["questions"] as? [[String: Any]] ?? []
        let questions = list.compactMap { item -> Question? in
            let labels = (item["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
            guard let text = item["question"] as? String, !labels.isEmpty else { return nil }
            return Question(text: text, options: labels, allowsMultiple: item["multiSelect"] as? Bool == true)
        }
        return questions.count == list.count ? questions : []
    }

    /// Paramètres d'« AskUserQuestion » complétés par les réponses, par question (comme dans le SDK).
    nonisolated static func answeredInput(_ input: [String: Any], answers: [String: String]) -> [String: Any] {
        var input = input
        input["answers"] = answers
        return input
    }

    /// Fin de la conversation (256 Ko), où se trouvent les derniers résultats d'outils.
    nonisolated static func transcriptTail(at path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        return (try? handle.readToEnd()).flatMap { String(decoding: $0, as: UTF8.self) }
    }

    /// Une ligne de la conversation est le résultat (tool_result) de cet appel d'outil.
    nonisolated static func containsResult(in text: String, for toolUseID: String) -> Bool {
        text.split(separator: "\n").contains { line in
            line.contains("\"tool_result\"") && line.contains("\"tool_use_id\":\"\(toolUseID)\"")
        }
    }

    /// Réponse de Claude en texte simple sur une ligne (sans titres, listes ni gras Markdown).
    nonisolated static func plainSummary(_ text: String) -> String {
        let cleaned =
            text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#>-*• ")) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
            .joined(separator: " ")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        return cleaned.count > 400 ? String(cleaned.prefix(400)) + "…" : cleaned
    }

    /// Comment se termine la conversation.
    enum TranscriptEnding: Equatable, Sendable {
        /// Tu l'as interrompue (Échap) : « [Request interrupted by user…] ».
        case interrupted
        /// Claude a répondu sans lancer d'outil, ou l'API a renvoyé une erreur : il a fini.
        case answered
        /// Autre chose (outil en cours, réflexion…).
        case other
    }

    /// Dernier échange de la conversation principale (les sous-agents sont ignorés).
    nonisolated static func ending(of text: String) -> TranscriptEnding {
        for line in text.split(separator: "\n").reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                let type = entry["type"] as? String, type == "user" || type == "assistant",
                entry["isSidechain"] as? Bool != true
            else { continue }
            guard let message = entry["message"] as? [String: Any] else { return .other }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if type == "assistant" {
                if entry["isApiErrorMessage"] as? Bool == true { return .answered }
                let hasTool = blocks.contains { $0["type"] as? String == "tool_use" }
                let hasText = blocks.contains { ($0["text"] as? String).map { !$0.isEmpty } ?? false }
                return !hasTool && hasText ? .answered : .other
            }
            let texts = (message["content"] as? String).map { [$0] } ?? blocks.compactMap { $0["text"] as? String }
            return texts.contains { $0.hasPrefix("[Request interrupted by user") } ? .interrupted : .other
        }
        return .other
    }

    /// L'erreur de l'API sur laquelle se termine la conversation principale, s'il y en a une.
    nonisolated static func apiFailure(in text: String, now: Date = Date()) -> ClaudeCodeSession.Failure? {
        for line in text.split(separator: "\n").reversed() {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                let type = entry["type"] as? String, type == "user" || type == "assistant",
                entry["isSidechain"] as? Bool != true
            else { continue }
            guard type == "assistant", entry["isApiErrorMessage"] as? Bool == true else { return nil }
            let blocks = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            let message = blocks.compactMap { $0["text"] as? String }.joined(separator: " ")
            let lower = message.lowercased()
            // « You've hit your limit · resets 3pm » ; un simple 429 passager n'annonce pas de fin.
            let isLimit = lower.contains("limit") && ["resets", "hit your", "limit reached"].contains { lower.contains($0) }
            let date = (entry["timestamp"] as? String).flatMap {
                try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))
            }
            return .init(
                id: entry["uuid"] as? String ?? message, kind: isLimit ? .limit : .error,
                resetsAt: isLimit ? resetDate(in: message, after: date ?? now) : nil)
        }
        return nil
    }

    /// « resets 3pm », « resets 12:10am (Europe/Paris) » : la prochaine fois qu'il sera cette heure.
    /// `nil` si l'heure n'est pas lisible ou si une date la précède (limite de la semaine).
    nonisolated static func resetDate(in message: String, after date: Date) -> Date? {
        guard let match = message.lowercased().firstMatch(of: /resets (?:at )?(\d{1,2})(?::(\d{2}))?\s?(am|pm)/),
            let hour = Int(match.1), (1...12).contains(hour)
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let zone = message.firstMatch(of: /\(([A-Za-z_]+\/[A-Za-z_\/]+|UTC)\)/) {
            calendar.timeZone = TimeZone(identifier: String(zone.1)) ?? .current
        }
        let parts = DateComponents(
            hour: hour % 12 + (match.3 == "pm" ? 12 : 0), minute: match.2.flatMap { Int($0) } ?? 0, second: 0)
        return calendar.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
    }
}
