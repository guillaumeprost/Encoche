import Foundation

/// Sessions Claude Code de l'app Claude : chacune est enregistrée dans
/// `~/Library/Application Support/Claude/claude-code-sessions/<compte>/<organisation>/local_….json`,
/// avec l'identifiant de la session Claude Code (`cliSessionId`) que reçoivent les hooks.
/// Le lien `claude://code/continue?session=local_…` ouvre l'app sur cette conversation.
enum ClaudeAppSessions {
    static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    }

    /// Identifiant de l'app (`local_…`) de la session Claude Code `cliID`, ou `nil` si l'app ne la connaît pas.
    static func localID(forCLISession cliID: String, root: URL = defaultRoot) -> String? {
        guard !cliID.isEmpty else { return nil }
        let fm = FileManager.default
        let needle = Data(cliID.utf8)
        for account in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            for organization in (try? fm.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? [] {
                for file in (try? fm.contentsOfDirectory(at: organization, includingPropertiesForKeys: nil)) ?? []
                where file.lastPathComponent.hasPrefix("local_") && file.pathExtension == "json" {
                    // Lecture rapide d'abord : la plupart des fichiers ne parlent pas de cette session.
                    guard let data = try? Data(contentsOf: file), data.range(of: needle) != nil,
                        let entry = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                        entry["isArchived"] as? Bool != true,
                        entry["cliSessionId"] as? String == cliID || entry["lastAssistantCliSessionId"] as? String == cliID,
                        let localID = entry["sessionId"] as? String
                    else { continue }
                    return localID
                }
            }
        }
        return nil
    }

    /// Lien qui ouvre l'app Claude sur cette conversation (`nil` pour un identifiant inattendu).
    static func url(forLocalSession localID: String) -> URL? {
        guard localID.wholeMatch(of: /local_[A-Za-z0-9-]{1,64}/) != nil else { return nil }
        return URL(string: "claude://code/continue?session=\(localID)&source=desktop_action")
    }
}
