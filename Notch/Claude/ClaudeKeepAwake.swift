import Foundation
import IOKit.pwr_mgt
import Observation

/// Garde l'écran allumé tant que Claude Code travaille ou t'attend : le Mac ne se met pas en
/// veille (Claude serait mis en pause), et l'économiseur d'écran reste visible pour suivre
/// son travail. Une fois tout terminé, l'écran peut s'éteindre après un court délai, le temps
/// de voir « Terminé » sur l'économiseur.
@MainActor
final class ClaudeKeepAwake {
    /// Après la fin du travail, on laisse l'écran allumé encore un peu.
    static let grace: TimeInterval = 3 * 60
    /// Une session qui t'attend depuis plus longtemps ne garde plus l'écran allumé.
    static let waitingLimit: TimeInterval = 30 * 60

    private let claudeCode: ClaudeCodeMonitor
    private let settings: AppSettings
    private let battery: BatteryMonitor
    private var assertion: IOPMAssertionID = 0
    private var lastActivity: Date?
    private var timer: Timer?

    private(set) var isHolding = false

    init(claudeCode: ClaudeCodeMonitor, settings: AppSettings, battery: BatteryMonitor) {
        self.claudeCode = claudeCode
        self.settings = settings
        self.battery = battery
        observe()
        // Délai de grâce, limite d'attente et passage sur batterie : revus régulièrement.
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
    }

    /// Réévalue dès qu'une session, un réglage ou l'alimentation change.
    private func observe() {
        withObservationTracking {
            evaluate()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    /// Claude a besoin du Mac : une session travaille, ou t'attend depuis peu.
    static func isActive(_ sessions: [ClaudeCodeSession], now: Date = Date()) -> Bool {
        sessions.contains { session in
            switch session.state {
            case .working: true
            case .waiting: now.timeIntervalSince(session.updatedAt) < waitingLimit
            default: false
            }
        }
    }

    private func evaluate() {
        let now = Date()
        let active = Self.isActive(claudeCode.sessions, now: now)
        if active { lastActivity = now }
        let powerAllowed = !battery.hasBattery || battery.isPluggedIn || settings.keepAwakeOnBattery
        let recent = lastActivity.map { now.timeIntervalSince($0) < Self.grace } ?? false
        setHolding(settings.keepAwakeForClaude && powerAllowed && (active || recent))
    }

    private func setHolding(_ hold: Bool) {
        guard hold != isHolding else { return }
        if hold {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Claude Code travaille" as CFString,
                &assertion)
            isHolding = result == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            assertion = 0
            isHolding = false
        }
    }
}
