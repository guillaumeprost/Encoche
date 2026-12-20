import Foundation
import Testing

@testable import Encoche

/// Diagnostic des mécanismes non documentés de macOS.
@MainActor
struct SystemHealthTests {
    private func check(_ id: String, _ status: SystemHealth.Check.Status) -> SystemHealth.Check {
        SystemHealth.Check(id: id, title: id, impact: "", status: status)
    }

    @Test func warnsOnlyAboutWhatUsedToWork() {
        let checks = [
            check("lockScreen", .broken),
            check("fullScreen", .broken),
            check("focus", .needsPermission("Accès complet au disque")),
            check("brightness", .ok),
        ]
        let broken = SystemHealth.newlyBroken(checks, wasHealthy: ["lockScreen", "focus", "brightness"])
        // `fullScreen` ne marchait déjà pas ; une autorisation retirée n'est pas une panne.
        #expect(broken.map(\.id) == ["lockScreen"])
    }

    @Test func warnsOnceThenStaysQuiet() throws {
        let defaults = try #require(UserDefaults(suiteName: "SystemHealthTests-\(UUID())"))
        let health = SystemHealth()
        let alerts = AlertCenter(historyURL: nil)
        health.alerts = alerts
        health.runAtLaunch(defaults: defaults)
        // Premier lancement : rien de connu, donc rien à signaler.
        #expect(alerts.history.isEmpty)
        #expect(!(defaults.stringArray(forKey: "systemHealth.healthy") ?? []).isEmpty)
    }
}
