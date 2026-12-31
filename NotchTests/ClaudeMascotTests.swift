import Foundation
import Testing

@testable import Encoche

/// Humeurs et animations du personnage de Claude Code.
struct ClaudeMascotTests {
    @Test func workingMoodFollowsTheTool() {
        #expect(ClaudeMascot.Mood.working(tool: nil, compacting: false) == .thinking)
        #expect(ClaudeMascot.Mood.working(tool: "Read", compacting: false) == .reading)
        #expect(ClaudeMascot.Mood.working(tool: "Grep", compacting: false) == .reading)
        #expect(ClaudeMascot.Mood.working(tool: "Edit", compacting: false) == .typing)
        #expect(ClaudeMascot.Mood.working(tool: "WebFetch", compacting: false) == .searching)
        #expect(ClaudeMascot.Mood.working(tool: "Bash", compacting: false) == .working)
        #expect(ClaudeMascot.Mood.working(tool: "Read", compacting: true) == .compacting)
    }

    @Test func idleBlinksAndGlances() {
        let cycle = 12.0 * 1000
        #expect(ClaudeMascot.idleFrame(at: cycle + 0.05).blinking)
        #expect(!ClaudeMascot.idleFrame(at: cycle + 1).blinking)
        #expect(ClaudeMascot.idleFrame(at: cycle + 4.1).blinking)
        #expect(ClaudeMascot.idleFrame(at: cycle + 8.5).gaze == -1)
        #expect(ClaudeMascot.idleFrame(at: cycle + 9.2).gaze == 1)
        #expect(ClaudeMascot.idleFrame(at: cycle + 10) == ClaudeMascot.IdleFrame())
    }
}
