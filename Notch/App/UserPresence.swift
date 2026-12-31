import AppKit
import Observation

/// Es-tu devant le Mac ? Économiseur d'écran, verrouillage, écran éteint, inactivité, et mise en
/// veille du Mac : observés une seule fois ici, pour tout Encoche.
@Observable
@MainActor
final class UserPresence {
    /// Sans toucher au Mac depuis aussi longtemps, tu es parti (même sans économiseur d'écran).
    nonisolated static let idleAway: TimeInterval = 10 * 60

    private(set) var screenSaverRunning = false
    private(set) var screenLocked = false
    private(set) var displayAsleep = false
    private(set) var idleLong = false

    /// Tu n'es pas devant le Mac.
    var isAway: Bool { Self.isAway(saver: screenSaverRunning, locked: screenLocked, displayAsleep: displayAsleep, idle: idleLong) }

    nonisolated static func isAway(saver: Bool, locked: Bool, displayAsleep: Bool, idle: Bool) -> Bool {
        saver || locked || displayAsleep || idle
    }

    @ObservationIgnored private var sleepHandlers: [@MainActor () -> Void] = []
    @ObservationIgnored private var wakeHandlers: [@MainActor () -> Void] = []
    @ObservationIgnored private var timer: Timer?

    init(listens: Bool = true) {
        guard listens else { return }
        let distributed = DistributedNotificationCenter.default()
        let flags: [(String, @MainActor (UserPresence) -> Void)] = [
            ("com.apple.screensaver.didstart", { $0.screenSaverRunning = true }),
            ("com.apple.screensaver.didstop", { $0.screenSaverRunning = false }),
            ("com.apple.screenIsLocked", { $0.screenLocked = true }),
            ("com.apple.screenIsUnlocked", { $0.unlocked() }),
        ]
        for (name, action) in flags {
            distributed.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, @MainActor (UserPresence) -> Void)] = [
            (NSWorkspace.screensDidSleepNotification, { $0.displayAsleep = true }),
            (NSWorkspace.screensDidWakeNotification, { $0.displayAsleep = false }),
            (NSWorkspace.willSleepNotification, { $0.willSleep() }),
            (NSWorkspace.didWakeNotification, { $0.didWake() }),
        ]
        for (name, action) in events {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
        // L'inactivité ne s'observe pas : on la relève souvent, pour voir vite ton retour.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIdle() }
        }
    }

    /// Juste avant que le Mac s'endorme.
    func onSleep(_ handler: @escaping @MainActor () -> Void) { sleepHandlers.append(handler) }

    /// Au réveil du Mac.
    func onWake(_ handler: @escaping @MainActor () -> Void) { wakeHandlers.append(handler) }

    private func willSleep() {
        for handler in sleepHandlers { handler() }
    }

    private func unlocked() {
        screenLocked = false
        screenSaverRunning = false
    }

    /// Filet de sécurité, comme au déverrouillage : si la fin de l'économiseur n'a pas été annoncée,
    /// la scène de Claude (tout l'écran) ne doit pas lui survivre.
    private func didWake() {
        displayAsleep = false
        screenSaverRunning = false
        for handler in wakeHandlers { handler() }
    }

    private func checkIdle() {
        let idle = Self.secondsSinceInput() >= Self.idleAway
        if idle != idleLong { idleLong = idle }
    }

    /// Temps écoulé depuis la dernière touche ou le dernier mouvement de souris.
    nonisolated static func secondsSinceInput() -> TimeInterval {
        [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .min() ?? 0
    }
}
