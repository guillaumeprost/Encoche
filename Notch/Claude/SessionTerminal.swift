import AppKit

/// Terminal où s'ouvrent les nouvelles sessions Claude Code.
enum SessionTerminal: String, CaseIterable, Identifiable {
    case terminal, iTerm, ghostty, warp

    var id: String { rawValue }

    var name: String {
        switch self {
        case .terminal: "Terminal"
        case .iTerm: "iTerm"
        case .ghostty: "Ghostty"
        case .warp: "Warp"
        }
    }

    nonisolated var bundleID: String {
        switch self {
        case .terminal: "com.apple.Terminal"
        case .iTerm: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        case .warp: "dev.warp.Warp-Stable"
        }
    }

    @MainActor
    static var installed: [SessionTerminal] {
        allCases.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    /// Celui choisi dans les réglages s'il est encore installé ; sinon le premier ouvert parmi iTerm,
    /// Ghostty et Warp ; à défaut, Terminal.
    static func pick(preferred: SessionTerminal?, installed: [SessionTerminal], running: Set<String>) -> SessionTerminal {
        if let preferred, installed.contains(preferred) { return preferred }
        return [.iTerm, .ghostty, .warp].first { running.contains($0.bundleID) } ?? .terminal
    }

    // MARK: - Ghostty

    /// Script qui lance `commands` (avec `t`, le terminal) dans l'onglet Ghostty de ce terminal.
    /// Il renvoie « ok » s'il l'a trouvé, « missing » sinon.
    nonisolated static func ghosttyScript(tty: String, _ commands: String) -> String {
        """
        tell application id "\(ghostty.bundleID)"
            repeat with t in terminals
                if tty of t is "\(AppleScriptRunner.escape(tty))" then
        \(commands)
                    return "ok"
                end if
            end repeat
        end tell
        return "missing"
        """
    }

    /// Script qui ouvre un onglet Ghostty (une fenêtre s'il n'y en a pas) et y lance la commande.
    nonisolated static func ghosttyLaunchScript(command: String) -> String {
        """
        tell application id "\(ghostty.bundleID)"
            activate
            set c to new surface configuration
            set initial input of c to "\(AppleScriptRunner.escape(command))" & linefeed
            if (count of windows) is 0 then
                new window with configuration c
            else
                new tab in front window with configuration c
            end if
        end tell
        return "ok"
        """
    }

    // MARK: - Warp

    /// Lien qui ouvre un onglet Warp dans ce dossier (Warp ne sait pas y lancer une commande).
    nonisolated static func warpURL(cwd: String) -> URL? {
        var components = URLComponents()
        components.scheme = "warp"
        components.host = "action"
        components.path = "/new_tab"
        components.queryItems = [.init(name: "path", value: cwd)]
        return components.url
    }
}
