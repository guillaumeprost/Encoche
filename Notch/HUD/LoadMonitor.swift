import AppKit
import Darwin

/// Une app qui s'emballe : un de ses processus occupe tout un cœur du processeur depuis une
/// minute, ou la mémoire du Mac est saturée. L'encoche prévient, avec un bouton pour la quitter.
///
/// Lecture toutes les 10 s du temps processeur de chaque processus de l'utilisateur (libproc,
/// aucune permission) ; les processus système (root) ne sont pas lisibles et donc ignorés.
@MainActor
final class LoadMonitor {
    var alerts: AlertCenter?
    var isEnabled: () -> Bool = { true }

    /// Au-dessus de 90 % d'un cœur pendant 6 lectures de suite (une minute).
    nonisolated static let cpuThreshold = 90.0
    nonisolated static let sustainedSamples = 6
    private static let interval: TimeInterval = 10
    /// Une même app n'est pas signalée deux fois dans la demi-heure.
    private static let quietPeriod: TimeInterval = 30 * 60

    private var timer: Timer?
    private var memorySource: DispatchSourceMemoryPressure?
    /// Temps processeur cumulé (ns) à la lecture précédente, par processus.
    private var lastCPU: [pid_t: UInt64] = [:]
    private var lastSample: UInt64 = 0
    /// Lectures consécutives au-dessus du seuil, par processus.
    private var hotStreak: [pid_t: Int] = [:]
    /// Dernière alerte par app (identifiant ou nom), et apps ignorées jusqu'à la fin de la session.
    private var alerted: [String: Date] = [:]
    private var ignored: Set<String> = []
    /// Alertes « s'emballe » affichées, par processus : retirées quand il se termine.
    private var openAlerts: [pid_t: UUID] = [:]
    private let ownPID = getpid()
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.memoryCritical() }
        }
        source.resume()
        memorySource = source
    }

    // MARK: - Processeur

    private func sample() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let elapsed = lastSample == 0 ? 0 : now - lastSample
        lastSample = now
        var current: [pid_t: UInt64] = [:]
        var streaks: [pid_t: Int] = [:]
        for pid in Self.allPIDs() where pid != ownPID {
            guard let cpu = cpuTime(of: pid) else { continue }
            current[pid] = cpu
            guard elapsed > 0, let previous = lastCPU[pid], cpu >= previous else { continue }
            let percent = Self.percent(cpuDelta: cpu - previous, elapsed: elapsed)
            guard percent >= Self.cpuThreshold else { continue }
            let streak = (hotStreak[pid] ?? 0) + 1
            streaks[pid] = streak
            if streak == Self.sustainedSamples { cpuRunaway(pid: pid, percent: percent) }
        }
        lastCPU = current
        hotStreak = streaks
        // Processus terminé (arrêté ailleurs, ou planté) : son alerte n'a plus lieu d'être.
        for (pid, alertID) in openAlerts where current[pid] == nil {
            alerts?.dismiss(alertID: alertID)
            openAlerts[pid] = nil
        }
    }

    /// Part d'un cœur utilisée entre deux lectures, en pourcents.
    nonisolated static func percent(cpuDelta: UInt64, elapsed: UInt64) -> Double {
        guard elapsed > 0 else { return 0 }
        return Double(cpuDelta) / Double(elapsed) * 100
    }

    private func cpuRunaway(pid: pid_t, percent: Double) {
        let owner = Owner(pid: pid)
        guard shouldAlert(owner.key) else { return }
        let cores = percent >= 150 ? "\(Int((percent / 100).rounded())) cœurs" : "\(min(Int(percent.rounded()), 100)) % d'un cœur"
        openAlerts[pid] = post(owner, title: "\(owner.name) s'emballe", body: "\(cores) du processeur depuis 1 min")
    }

    // MARK: - Mémoire

    /// macOS signale une mémoire saturée : on nomme l'app qui en prend le plus.
    private func memoryCritical() {
        guard let (pid, bytes) = largestApp() else { return }
        let owner = Owner(pid: pid)
        guard shouldAlert(owner.key) else { return }
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
        post(owner, title: "Mémoire saturée", body: "\(owner.name) en occupe \(size)")
    }

    private func largestApp() -> (pid_t, UInt64)? {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID }
            .compactMap { app in Self.taskInfo(of: app.processIdentifier).map { (app.processIdentifier, $0.pti_resident_size) } }
            .max { $0.1 < $1.1 }
    }

    // MARK: - Alerte

    /// L'app à qui appartient le processus (Chrome pour « Google Chrome Helper »), sinon le processus.
    ///
    /// Seulement si son exécutable est dans le paquet de l'app : une commande lancée dans un
    /// terminal reste un processus à part (« Quitter » fermerait sinon tout le Terminal).
    private struct Owner {
        let key: String
        let name: String
        let pid: pid_t
        let app: NSRunningApplication?

        @MainActor
        init(pid: pid_t) {
            self.pid = pid
            let candidate = ProcessOwner.app(of: pid)
            if let candidate, let bundle = candidate.bundleURL?.path,
                LoadMonitor.executablePath(pid)?.hasPrefix(bundle + "/") == true
            {
                app = candidate
            } else {
                app = nil
            }
            name = app?.localizedName ?? LoadMonitor.processName(pid) ?? "Un processus"
            key = app?.bundleIdentifier ?? name
        }
    }

    private func shouldAlert(_ key: String) -> Bool {
        guard isEnabled(), !ignored.contains(key) else { return false }
        if let last = alerted[key], Date().timeIntervalSince(last) < Self.quietPeriod { return false }
        alerted[key] = Date()
        return true
    }

    @discardableResult
    private func post(_ owner: Owner, title: String, body: String) -> UUID {
        let icon: NotchAlert.Icon = owner.app?.bundleIdentifier.map { .app(bundleID: $0) } ?? .symbol("cpu", .orange)
        var buttons: [NotchAlert.Button] = []
        if let app = owner.app {
            buttons.append(.init(label: "Quitter", role: .destructive) { app.terminate() })
        } else {
            let pid = owner.pid
            buttons.append(.init(label: "Arrêter", role: .destructive) { kill(pid, SIGTERM) })
        }
        buttons.append(.init(label: "Ignorer", role: .normal) { [weak self] in self?.ignored.insert(owner.key) })
        let alert = NotchAlert(
            icon: icon, source: "Charge du Mac", title: title, body: body,
            action: .run { Self.openActivityMonitor() }, buttons: buttons)
        alerts?.post(alert)
        return alert.id
    }

    private static func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    // MARK: - libproc

    private static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(filled, 0)))).filter { $0 > 0 }
    }

    private static func taskInfo(of pid: pid_t) -> proc_taskinfo? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size ? info : nil
    }

    /// Temps processeur cumulé en nanosecondes (libproc le donne en unités de `mach_absolute_time`).
    private func cpuTime(of pid: pid_t) -> UInt64? {
        guard let info = Self.taskInfo(of: pid) else { return nil }
        let ticks = info.pti_total_user + info.pti_total_system
        return ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
    }

    fileprivate static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(length), as: UTF8.self)
    }

    fileprivate static func processName(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = Int(proc_name(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(length), as: UTF8.self)
    }
}
