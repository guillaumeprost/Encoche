import Foundation
import Testing

@testable import Encoche

/// Suivi de la PR des sessions Claude Code (sortie de `gh pr view --json`).
struct ClaudePRWatchTests {
    private func json(_ checks: String, reviews: String = "[]", comments: String = "[]", state: String = "OPEN") -> Data {
        Data(
            """
            {"number": 12, "title": "Ajoute X", "url": "https://github.com/o/r/pull/12", "state": "\(state)",
             "reviewDecision": "", "statusCheckRollup": \(checks), "reviews": \(reviews), "comments": \(comments)}
            """.utf8)
    }

    private func pr(_ checks: String, comments: String = "[]", state: String = "OPEN") throws -> ClaudePRWatch.PullRequest {
        try #require(ClaudePRWatch.parse(json(checks, comments: comments, state: state)))
    }

    private let running = #"[{"__typename":"CheckRun","name":"build","status":"IN_PROGRESS","conclusion":""}]"#
    private let green = #"[{"__typename":"CheckRun","name":"build","status":"COMPLETED","conclusion":"SUCCESS"}]"#
    private let red = """
        [{"__typename":"CheckRun","name":"build","status":"COMPLETED","conclusion":"FAILURE"},
         {"__typename":"StatusContext","context":"ci/lint","state":"SUCCESS"}]
        """
    private let comment = #"[{"author":{"login":"marie"},"body":"Pourquoi ce force unwrap ?","createdAt":"2026-12-20T10:00:00Z"}]"#

    @Test func readsChecks() throws {
        #expect(try pr("[]").checks == .none)
        #expect(try pr(running).checks == .pending)
        #expect(try pr(green).checks == .success)
        let failed = try pr(red)
        #expect(failed.checks == .failure)
        #expect(failed.failing == ["build"])
        let external = try pr(#"[{"__typename":"StatusContext","context":"vercel","state":"PENDING"}]"#)
        #expect(external.checks == .pending)
    }

    @MainActor
    @Test func anErrorIsNotAMissingPullRequest() throws {
        let alerts = AlertCenter()
        let watch = ClaudePRWatch(claudeCode: ClaudeCodeMonitor(listens: false), settings: AppSettings(), alerts: alerts)
        // Déjà là au premier regard : rien à annoncer.
        watch.apply(["/p": .found(try pr(running))])
        #expect(alerts.current == nil)
        // Hors ligne : on garde ce qu'on savait, et rien n'est « ouvert » au retour.
        watch.apply(["/p": .failed])
        #expect(watch.pullRequests["/p"]?.number == 12)
        watch.apply(["/p": .found(try pr(running))])
        #expect(alerts.current == nil)
        watch.apply(["/p": .none])
        #expect(watch.pullRequests["/p"] == nil)
        watch.apply(["/p": .found(try pr(running))])
        #expect(alerts.current != nil)
    }

    @Test func announcesTransitionsOnce() throws {
        let pending = try pr(running)
        #expect(ClaudePRWatch.changes(from: nil, to: pending) == [.opened])
        #expect(ClaudePRWatch.changes(from: pending, to: pending).isEmpty)
        let failed = try pr(red)
        #expect(ClaudePRWatch.changes(from: pending, to: failed) == [.checksFailed(["build"])])
        #expect(ClaudePRWatch.changes(from: failed, to: failed).isEmpty)
        #expect(ClaudePRWatch.changes(from: failed, to: try pr(green)) == [.checksPassed])
        // Pas de « CI verte » sans passage par l'attente ou l'échec.
        #expect(ClaudePRWatch.changes(from: try pr("[]"), to: try pr(green)).isEmpty)
    }

    @Test func announcesCommentsAndMerge() throws {
        let before = try pr(green)
        let commented = try pr(green, comments: comment)
        #expect(ClaudePRWatch.changes(from: before, to: commented) == [.feedback])
        #expect(commented.lastFeedback?.author == "marie")
        let merged = try pr(green, comments: comment, state: "MERGED")
        #expect(ClaudePRWatch.changes(from: commented, to: merged) == [.merged])
        // Une PR déjà fusionnée découverte d'un coup n'est pas annoncée comme ouverte.
        #expect(ClaudePRWatch.changes(from: nil, to: merged).isEmpty)
    }

    @Test func promptsStayOnOneLine() {
        #expect(!ClaudePrompts.fixCI(number: 3, failing: ["build", "lint"]).contains("\n"))
        #expect(ClaudePrompts.fixCI(number: 3, failing: ["build"]).contains("#3"))
        #expect(!ClaudePrompts.addressReview(number: 3).contains("\n"))
    }
}
