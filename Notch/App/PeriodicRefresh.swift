import AppKit

/// Relance une lecture à intervalle régulier, et au réveil du Mac (les minuteries dorment avec lui).
@MainActor
final class PeriodicRefresh {
    private let timer: Timer
    private let wakeObserver: NSObjectProtocol

    init(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { action() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { action() }
        }
    }
}
