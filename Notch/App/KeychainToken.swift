import Foundation

/// Un jeton dans le Trousseau de session, lu et écrit avec l'outil `security`, comme la connexion
/// de Claude Code.
///
/// Créé par l'app elle-même, l'élément n'était autorisé que pour une compilation précise
/// d'Encoche (sans identifiant d'équipe, macOS retient son empreinte) : le Trousseau redemandait
/// l'accès après chaque mise à jour. L'outil `security`, lui, reste le même.
struct KeychainToken: Sendable {
    let service: String

    nonisolated static let account = "api-token"
    private nonisolated static let tool = "/usr/bin/security"

    /// Le jeton enregistré, `nil` s'il n'y en a pas.
    nonisolated func read() async -> String? {
        guard
            let output = await ProcessRunner.run(
                Self.tool, ["find-generic-password", "-s", service, "-a", Self.account, "-w"]),
            output.status == 0
        else { return nil }
        let token = output.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    /// Enregistre le jeton (remplace l'ancien). `false` si l'outil a échoué.
    @discardableResult
    nonisolated func save(_ token: String) async -> Bool {
        guard let command = addCommand(token) else { return false }
        // Le jeton passe par l'entrée standard (mode interactif) : pas dans les arguments.
        return await ProcessRunner.run(Self.tool, ["-i"], input: Data(command.utf8))?.status == 0
    }

    nonisolated func delete() async {
        _ = await ProcessRunner.run(Self.tool, ["delete-generic-password", "-s", service, "-a", Self.account])
    }

    /// Commande `security -i` qui enregistre le jeton, `nil` pour un jeton vide ou sur
    /// plusieurs lignes.
    nonisolated func addCommand(_ token: String) -> String? {
        guard !token.isEmpty, !token.contains(where: \.isNewline) else { return nil }
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        return "add-generic-password -U -s \(quoted(service)) -a \(quoted(Self.account)) -w \(quoted(token))\n"
    }
}
