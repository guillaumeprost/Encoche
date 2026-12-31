import Foundation
import Testing

@testable import Encoche

struct SessionTerminalTests {
    private let ghostty = SessionTerminal.ghostty.bundleID
    private let warp = SessionTerminal.warp.bundleID

    @Test func usesTheChosenTerminalWhileItIsInstalled() {
        #expect(SessionTerminal.pick(preferred: .warp, installed: [.terminal, .warp], running: [ghostty]) == .warp)
        #expect(SessionTerminal.pick(preferred: .warp, installed: [.terminal, .ghostty], running: [ghostty]) == .ghostty)
    }

    @Test func otherwiseUsesTheOneThatIsOpen() {
        #expect(SessionTerminal.pick(preferred: nil, installed: SessionTerminal.allCases, running: [warp, ghostty]) == .ghostty)
        #expect(SessionTerminal.pick(preferred: nil, installed: SessionTerminal.allCases, running: []) == .terminal)
    }

    @Test func ghosttyScriptTargetsTheTerminalOfTheSession() {
        let script = SessionTerminal.ghosttyScript(tty: #"/dev/ttys"04"#, "focus t")
        #expect(script.contains(#"if tty of t is "/dev/ttys\"04" then"#))
        #expect(script.contains("focus t"))
    }

    @Test func ghosttyCommandIsEscaped() {
        #expect(SessionTerminal.ghosttyLaunchScript(command: #"echo "a""#).contains(#""echo \"a\"" & linefeed"#))
    }

    @Test func warpOpensATabInTheFolder() {
        #expect(SessionTerminal.warpURL(cwd: "/Users/me/Mon projet")?.absoluteString == "warp://action/new_tab?path=/Users/me/Mon%20projet")
    }

    /// Un titre d'erreur Sentry peut contenir n'importe quoi : ⌃C ou Échap ne doivent pas atteindre le terminal.
    @Test func controlCharactersNeverReachTheTerminal() {
        #expect(ClaudeReply.sanitized("a\u{3}b\u{1B}c\td") == "a b c d")
    }
}
