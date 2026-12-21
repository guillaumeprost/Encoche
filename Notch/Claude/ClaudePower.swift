import AppKit
import IOKit.pwr_mgt
import Observation

/// Tout ce qu'Encoche décide sur la veille du Mac pendant que Claude Code travaille :
/// - écran allumé tant qu'une session travaille ou t'attend, puis encore 3 minutes, le temps de
///   voir « Terminé » sur l'économiseur (le Mac ne dort pas : Claude serait mis en pause) ;
/// - Mac éveillé, écran éteint possible, tant qu'une reprise après la limite ou une demande de la
///   file doit partir ;
/// - l'économiseur lancé à la place de macOS, qui ne le lance plus tant que l'écran est tenu ;
/// - le Mac endormi une fois tout terminé, si tu l'as demandé.
///
/// Sur batterie, rien n'est tenu sauf si tu l'as permis.
@Observable
@MainActor
final class ClaudePower {
    struct Options: Equatable {
        var keepAwake = true
        var onBattery = false
    }

    /// Ce qu'il faut tenir à cet instant.
    struct Plan: Equatable {
        /// Écran allumé (et donc Mac éveillé).
        var holdDisplay = false
        /// Mac éveillé, écran éteint possible.
        var holdSystem = false
        /// Une reprise ou une demande attend, mais la batterie ne permet pas de garder le Mac éveillé.
        var blockedByBattery = false
    }

    /// Après la fin du travail, on laisse l'écran allumé encore un peu.
    nonisolated static let grace: TimeInterval = 3 * 60
    /// Une session qui t'attend depuis plus longtemps ne garde plus l'écran allumé.
    nonisolated static let waitingLimit: TimeInterval = 30 * 60
    /// Tout fini depuis autant de temps, et personne au clavier : le Mac peut s'endormir.
    nonisolated static let sleepDelay: TimeInterval = 120

    private(set) var plan = Plan()
    /// Endormir le Mac une fois tout terminé (une seule fois).
    var sleepsWhenDone = false {
        didSet {
            sawActivity = false
            quietSince = nil
        }
    }

    @ObservationIgnored private let claudeCode: ClaudeCodeMonitor
    @ObservationIgnored private let night: ClaudeNight
    @ObservationIgnored private let presence: UserPresence
    @ObservationIgnored private let alerts: AlertCenter
    @ObservationIgnored private weak var settings: AppSettings?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastActivity: Date?
    /// L'économiseur a déjà été lancé pour cette période d'inactivité.
    @ObservationIgnored private var startedSaver = false
    @ObservationIgnored private var warnedBattery = false
    @ObservationIgnored private var sawActivity = false
    @ObservationIgnored private var quietSince: Date?
    @ObservationIgnored private var displayAssertion: IOPMAssertionID = 0
    @ObservationIgnored private var systemAssertion: IOPMAssertionID = 0

    // Remplaçables dans les tests.
    @ObservationIgnored var options: @MainActor () -> Options
    @ObservationIgnored var onMains: @MainActor () -> Bool
    @ObservationIgnored var idleTime: @MainActor () -> TimeInterval = { UserPresence.secondsSinceInput() }
    @ObservationIgnored var saverDelay: @MainActor () -> TimeInterval? = { ClaudePower.systemSaverDelay() }
    @ObservationIgnored var startSaver: @MainActor () -> Void = {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"),
            configuration: NSWorkspace.OpenConfiguration())
    }
    @ObservationIgnored var sleepMac: @MainActor () -> Void = {
        Task { _ = await ProcessRunner.run("/usr/bin/pmset", ["sleepnow"]) }
    }
    @ObservationIgnored var apply: (@MainActor (Plan) -> Void)?

    init(
        claudeCode: ClaudeCodeMonitor, night: ClaudeNight, settings: AppSettings, battery: BatteryMonitor,
        presence: UserPresence, alerts: AlertCenter, runs: Bool = true
    ) {
        self.claudeCode = claudeCode
        self.night = night
        self.presence = presence
        self.alerts = alerts
        self.settings = settings
        options = { [weak settings] in
            Options(keepAwake: settings?.keepAwakeForClaude ?? true, onBattery: settings?.keepAwakeOnBattery ?? false)
        }
        onMains = { [weak battery] in
            guard let battery else { return true }
            return !battery.hasBattery || battery.isPluggedIn
        }
        guard runs else { return }
        observe()
        // Délai de grâce, inactivité et mise en veille demandée : revus régulièrement.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Réévalue dès qu'une session, un réglage, l'alimentation ou la file change.
    private func observe() {
        withObservationTracking {
            tick()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    // MARK: - Décisions

    /// Claude a besoin du Mac : une session travaille, ou t'attend depuis peu.
    nonisolated static func isActive(_ sessions: [ClaudeCodeSession], now: Date = Date()) -> Bool {
        sessions.contains { session in
            switch session.state {
            case .working: true
            case .waiting: now.timeIntervalSince(session.updatedAt) < waitingLimit
            default: false
            }
        }
    }

    /// `recent` : une session était active il y a moins de 3 minutes. `expecting` : une reprise
    /// ou une demande de la file doit partir.
    nonisolated static func plan(recent: Bool, expecting: Bool, options: Options, onMains: Bool) -> Plan {
        let power = onMains || options.onBattery
        return Plan(
            holdDisplay: options.keepAwake && power && recent,
            // Sans le Mac éveillé, la reprise que tu as demandée échouerait : pas besoin de
            // l'écran allumé pour ça.
            holdSystem: expecting && power,
            blockedByBattery: expecting && !power)
    }

    /// Délai de l'économiseur choisi dans les réglages (20 min par défaut), `nil` s'il est désactivé.
    nonisolated static func saverDelay(_ idleTime: Any?) -> TimeInterval? {
        guard let idleTime else { return 20 * 60 }
        guard let seconds = (idleTime as? NSNumber)?.doubleValue ?? (idleTime as? String).flatMap(Double.init),
            seconds > 0
        else { return nil }
        return seconds
    }

    nonisolated static func systemSaverDelay() -> TimeInterval? {
        saverDelay(
            CFPreferencesCopyValue(
                "idleTime" as CFString, "com.apple.screensaver" as CFString, kCFPreferencesCurrentUser,
                kCFPreferencesCurrentHost))
    }

    /// L'économiseur doit-il être lancé à la place de macOS ? Il ne le lance plus tant que
    /// l'écran est tenu allumé.
    nonisolated static func shouldStartSaver(
        holding: Bool, idle: TimeInterval, delay: TimeInterval?, saverRunning: Bool, alreadyStarted: Bool
    ) -> Bool {
        guard holding, let delay, !saverRunning, !alreadyStarted else { return false }
        return idle >= delay
    }

    // MARK: - Boucle

    func tick(now: Date = Date()) {
        let active = Self.isActive(claudeCode.sessions, now: now)
        if active { lastActivity = now }
        let recent = lastActivity.map { now.timeIntervalSince($0) < Self.grace } ?? false
        let next = Self.plan(recent: recent, expecting: night.needsMac, options: options(), onMains: onMains())
        if next != plan { plan = next }
        hold(next)
        warnIfBlocked(next)
        startSaverIfIdle()
        sleepIfDone(busy: active || night.isBusy, now: now)
    }

    private func startSaverIfIdle() {
        let idle = idleTime()
        let delay = saverDelay()
        // De retour devant le Mac : la prochaine absence pourra relancer l'économiseur.
        if let delay, idle < delay { startedSaver = false }
        guard
            Self.shouldStartSaver(
                holding: plan.holdDisplay, idle: idle, delay: delay, saverRunning: presence.screenSaverRunning,
                alreadyStarted: startedSaver)
        else { return }
        startedSaver = true
        startSaver()
    }

    private func sleepIfDone(busy: Bool, now: Date) {
        guard sleepsWhenDone else { return }
        if busy {
            sawActivity = true
            quietSince = nil
            return
        }
        // Armé sans rien en cours : on attend un premier travail.
        guard sawActivity else { return }
        let since = quietSince ?? now
        quietSince = since
        guard now.timeIntervalSince(since) >= Self.sleepDelay, idleTime() >= Self.sleepDelay else { return }
        sleepsWhenDone = false
        sleepMac()
    }

    /// Une fois par attente : sur batterie, le Mac peut s'endormir avant que la demande parte.
    private func warnIfBlocked(_ plan: Plan) {
        guard plan.blockedByBattery else {
            warnedBattery = false
            return
        }
        guard !warnedBattery else { return }
        warnedBattery = true
        var alert = NotchAlert(
            icon: .symbol("battery.25percent", .orange), source: "Claude Code",
            title: String(localized: "Sur batterie, le Mac peut s'endormir"),
            body: String(localized: "Une reprise ou une demande attend. Branche le Mac, ou garde-le éveillé sur batterie."),
            action: nil)
        alert.buttons = [
            .init(label: String(localized: "OK"), role: .normal) {},
            .init(label: String(localized: "Garder éveillé"), role: .primary) { [weak self] in self?.settings?.keepAwakeOnBattery = true },
        ]
        alerts.post(alert)
    }

    // MARK: - Assertions

    private func hold(_ plan: Plan) {
        if let apply {
            apply(plan)
            return
        }
        Self.set(
            &displayAssertion, plan.holdDisplay, type: kIOPMAssertionTypePreventUserIdleDisplaySleep,
            reason: "Claude Code travaille")
        Self.set(
            &systemAssertion, plan.holdSystem, type: kIOPMAssertionTypePreventUserIdleSystemSleep,
            reason: "Claude Code va reprendre")
    }

    private static func set(_ assertion: inout IOPMAssertionID, _ on: Bool, type: String, reason: String) {
        if on, assertion == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(
                type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
                == kIOReturnSuccess
            {
                assertion = id
            }
        } else if !on, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }
}
