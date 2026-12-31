import AppKit
import IOKit.pwr_mgt
import Observation

/// Garde l'écran allumé tant que Claude Code travaille ou t'attend : le Mac ne se met pas en
/// veille (Claude serait mis en pause), et l'économiseur d'écran reste visible pour suivre
/// son travail. Une fois tout terminé, l'écran peut s'éteindre après un court délai, le temps
/// de voir « Terminé » sur l'économiseur.
///
/// Tant que l'écran est tenu allumé, macOS ne lance plus l'économiseur de lui-même : on le
/// lance à sa place, après le même temps d'inactivité que celui choisi dans les réglages.
@MainActor
final class ClaudeKeepAwake {
    /// Après la fin du travail, on laisse l'écran allumé encore un peu.
    static let grace: TimeInterval = 3 * 60
    /// Une session qui t'attend depuis plus longtemps ne garde plus l'écran allumé.
    static let waitingLimit: TimeInterval = 30 * 60

    private let claudeCode: ClaudeCodeMonitor
    private let settings: AppSettings
    private let battery: BatteryMonitor
    /// Une reprise ou une demande va partir : le Mac reste éveillé, écran éteint possible.
    private let isExpecting: @MainActor () -> Bool
    private var assertion: IOPMAssertionID = 0
    private var systemAssertion: IOPMAssertionID = 0
    private var lastActivity: Date?
    private var timer: Timer?
    private var saverRunning = false
    /// L'économiseur a déjà été lancé pour cette période d'inactivité.
    private var startedSaver = false

    private(set) var isHolding = false

    init(
        claudeCode: ClaudeCodeMonitor, settings: AppSettings, battery: BatteryMonitor,
        isExpecting: @escaping @MainActor () -> Bool = { false }
    ) {
        self.isExpecting = isExpecting
        self.claudeCode = claudeCode
        self.settings = settings
        self.battery = battery
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saverRunning = true }
        }
        center.addObserver(forName: .init("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saverRunning = false }
        }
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
        let allowed = settings.keepAwakeForClaude && powerAllowed
        setHolding(allowed && (active || recent))
        setHoldingSystem(isExpecting() && allowed)
        startSaverIfIdle()
    }

    /// Délai de l'économiseur choisi dans les réglages (20 min par défaut), `nil` s'il est
    /// désactivé.
    static func saverDelay(_ idleTime: Any?) -> TimeInterval? {
        guard let idleTime else { return 20 * 60 }
        guard let seconds = (idleTime as? NSNumber)?.doubleValue ?? (idleTime as? String).flatMap(Double.init),
            seconds > 0
        else { return nil }
        return seconds
    }

    /// L'économiseur doit-il être lancé à la place de macOS ?
    static func shouldStartSaver(
        holding: Bool, idle: TimeInterval, delay: TimeInterval?, saverRunning: Bool, alreadyStarted: Bool
    ) -> Bool {
        guard holding, let delay, !saverRunning, !alreadyStarted else { return false }
        return idle >= delay
    }

    private func startSaverIfIdle() {
        let idle = ClaudeNight.secondsSinceInput()
        let value = CFPreferencesCopyValue(
            "idleTime" as CFString, "com.apple.screensaver" as CFString, kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost)
        let delay = Self.saverDelay(value)
        // De retour devant le Mac : la prochaine absence pourra relancer l'économiseur.
        if let delay, idle < delay { startedSaver = false }
        guard
            Self.shouldStartSaver(
                holding: isHolding, idle: idle, delay: delay, saverRunning: saverRunning, alreadyStarted: startedSaver)
        else { return }
        // Film, visio… : une autre app garde l'écran allumé, macOS n'aurait pas lancé l'économiseur.
        guard !Self.isDisplayHeldByAnotherApp() else { return }
        startedSaver = true
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"),
            configuration: NSWorkspace.OpenConfiguration())
    }

    /// Une autre app empêche-t-elle l'écran de s'éteindre ?
    private static func isDisplayHeldByAnotherApp() -> Bool {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
            let assertions = result?.takeRetainedValue() as? [Int: [[String: Any]]]
        else { return false }
        return holdsDisplay(assertions, except: Int(getpid()))
    }

    nonisolated static func holdsDisplay(_ assertions: [Int: [[String: Any]]], except pid: Int) -> Bool {
        let types = [kIOPMAssertionTypePreventUserIdleDisplaySleep, kIOPMAssertionTypeNoDisplaySleep]
        return assertions.contains { owner, list in
            owner != pid
                && list.contains { assertion in
                    (assertion[kIOPMAssertionTypeKey] as? String).map(types.contains) == true
                        && assertion[kIOPMAssertionLevelKey] as? Int != kIOPMAssertionLevelOff
                }
        }
    }

    private func setHoldingSystem(_ hold: Bool) {
        if hold, systemAssertion == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Claude Code va reprendre" as CFString, &systemAssertion)
        } else if !hold, systemAssertion != 0 {
            IOPMAssertionRelease(systemAssertion)
            systemAssertion = 0
        }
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
