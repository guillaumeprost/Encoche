import AppKit
import SwiftUI

/// Ce que fait Claude Code, en plein écran à la place de l'économiseur d'écran : la mascotte en
/// grand, et une carte par session (tâche en cours, plan coché en direct, temps écoulé).
/// Sans activité de Claude, la mascotte dort au-dessus des dernières sessions terminées.
@MainActor
final class ScreenSaverOverlay {
    private let services: AppServices
    private var windows: [NSWindow] = []

    init(services: AppServices) {
        self.services = services
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show() }
        }
        center.addObserver(forName: .init("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        // Filet de sécurité : la scène couvre tout l'écran, elle ne doit jamais survivre à l'économiseur.
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func show() {
        guard services.settings.claudeScreenSaver, windows.isEmpty else { return }
        // La scène complète sur l'écran principal ; la mascotte seule sur les autres.
        for (index, screen) in NSScreen.screens.enumerated() {
            let window = NSPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            // Juste au-dessus des fenêtres de l'économiseur d'écran.
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.canBecomeVisibleWithoutLogin = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            window.contentView = NSHostingView(
                rootView: ClaudeScreenSaverScene(compact: index > 0)
                    .environment(services.claudeCode)
                    .environment(services.claudeQuota)
                    .environment(services.claudeNight)
                    .environment(services.settings)
                    .environment(\.colorScheme, .dark))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            // Sur macOS 26, l'économiseur s'affiche sous la protection de l'écran verrouillé :
            // une fenêtre ordinaire resterait cachée dessous.
            LockScreenSpace.shared?.add(window)
            windows.append(window)
        }
    }

    private func hide() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows = []
    }
}

// MARK: - Scène

/// Sessions à montrer : celles qui travaillent ou t'attendent, et celles finies depuis peu.
enum ClaudeScreenSaverContent {
    static let recentDone: TimeInterval = 15 * 60
    static let maxSessions = 3

    /// Sans activité, les sessions finies depuis moins longtemps restent en souvenir.
    static let restingWindow: TimeInterval = 12 * 3600

    /// Les dernières sessions terminées, les plus récentes d'abord.
    static func resting(_ sessions: [ClaudeCodeSession], now: Date = Date()) -> [ClaudeCodeSession] {
        let done = sessions.filter { $0.state == .done && now.timeIntervalSince($0.updatedAt) < restingWindow }
        return Array(done.sorted { $0.updatedAt > $1.updatedAt }.prefix(maxSessions))
    }

    static func sessions(_ sorted: [ClaudeCodeSession], now: Date = Date()) -> [ClaudeCodeSession] {
        let shown = sorted.filter { session in
            switch session.state {
            case .working, .waiting: true
            case .done: now.timeIntervalSince(session.updatedAt) < recentDone
            default: false
            }
        }
        return Array(shown.prefix(maxSessions))
    }

    /// « Claude travaille », « Claude t'attend »…, selon la session la plus urgente.
    static func headline(_ sessions: [ClaudeCodeSession]) -> String {
        if sessions.isEmpty { return String(localized: "Claude se repose") }
        let waiting = sessions.filter { $0.state == .waiting }.count
        let working = sessions.filter { $0.state == .working }.count
        if waiting > 1 { return String(localized: "\(waiting) sessions t'attendent") }
        if waiting == 1 { return String(localized: "Claude t'attend") }
        if working > 1 { return String(localized: "Claude travaille sur \(working) sessions") }
        if working == 1 { return String(localized: "Claude travaille") }
        if sessions.contains(where: { $0.failure?.kind == .limit }) { return String(localized: "Claude attend la fin de la limite") }
        if sessions.contains(where: { $0.failure != nil }) { return String(localized: "Claude s'est arrêté") }
        return String(localized: "Claude a terminé")
    }

    /// Humeur de la grande mascotte : elle t'appelle, travaille, fête la fin, s'inquiète si les
    /// tests ont échoué, puis s'endort quand tout est fini depuis un moment.
    static func mood(
        _ sessions: [ClaudeCodeSession], workingMood: ClaudeMascot.Mood?, celebrating: Bool, now: Date = Date()
    ) -> ClaudeMascot.Mood {
        if sessions.contains(where: { $0.state == .waiting }) { return .waiting }
        if let workingMood { return workingMood }
        if celebrating { return .celebrating }
        if sessions.isEmpty { return .sleeping }
        let lastDone = sessions.map(\.updatedAt).max() ?? now
        let quiet = now.timeIntervalSince(lastDone)
        if quiet < 60, sessions.contains(where: { $0.testsPassed == false }) { return .worried }
        return quiet > 120 ? .sleeping : .idle
    }

    /// La nuit (22 h – 7 h), la scène se fait discrète.
    static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 22 || hour < 7
    }
}

struct ClaudeScreenSaverScene: View {
    /// Écran secondaire : la mascotte et le titre seulement.
    var compact = false
    @Environment(ClaudeCodeMonitor.self) private var monitor
    @Environment(ClaudeQuota.self) private var quota
    @Environment(AppSettings.self) private var settings

    var body: some View {
        // Une image par seconde : le temps écoulé, la lueur et la dérive anti-marquage.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let sessions = ClaudeScreenSaverContent.sessions(monitor.sortedSessions, now: context.date)
            let night = settings.screenSaverNightDim && ClaudeScreenSaverContent.isNight(context.date)
            let waiting = sessions.contains { $0.state == .waiting }
            ZStack {
                // Opaque : la scène remplace l'économiseur de macOS.
                Color.black
                if waiting { glow(at: context.date, night: night).transition(.opacity) }
                content(sessions, now: context.date)
                    .opacity(night ? 0.45 : 1)
                    .offset(drift(at: context.date))
                    .transition(.opacity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.smooth(duration: 0.8), value: sessions.isEmpty)
            .animation(.smooth(duration: 0.8), value: waiting)
            .animation(.smooth(duration: 0.5), value: sessions.map(\.id))
        }
        .ignoresSafeArea()
    }

    /// Une session t'attend : une lueur orange monte du bas de l'écran, et respire.
    private func glow(at date: Date, night: Bool) -> some View {
        let breath = (sin(date.timeIntervalSinceReferenceDate * .pi / 2) + 1) / 2
        return RadialGradient(
            colors: [Color.claude.opacity((night ? 0.18 : 0.35) * (0.5 + breath / 2)), .clear],
            center: .bottom, startRadius: 0, endRadius: 900
        )
        .animation(.easeInOut(duration: 1), value: breath)
    }

    private func content(_ sessions: [ClaudeCodeSession], now: Date) -> some View {
        VStack(spacing: 28) {
            Text(now, format: .dateTime.hour().minute())
                .font(.system(size: compact ? 40 : 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.35))

            ClaudeMascot(mood: mood(sessions, now: now))
                .frame(width: compact ? 140 : 200)
                .shadow(color: Color.claude.opacity(0.45), radius: 30)

            Text(ClaudeScreenSaverContent.headline(sessions))
                .font(.system(size: compact ? 26 : 34, weight: .bold, design: .rounded))
                .foregroundStyle(sessions.contains { $0.state == .waiting } ? Color.claude : .white)

            if !compact {
                // Rien en cours : les dernières sessions terminées, en souvenir.
                let cards = sessions.isEmpty ? ClaudeScreenSaverContent.resting(monitor.sessions, now: now) : sessions
                HStack(alignment: .top, spacing: 20) {
                    ForEach(cards) { session in
                        ScreenSaverSessionCard(session: session, mood: cardMood(session), now: now)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }
                }
                .padding(.top, 8)
                .frame(maxWidth: 1200)

                quotaLine
            }
        }
        .padding(60)
    }

    /// « Quota 5 h : 62 % · semaine : 30 % ».
    @ViewBuilder
    private var quotaLine: some View {
        let parts = [
            quota.fiveHour.map { String(localized: "5 h : \(Int(($0.used * 100).rounded())) %") + reset($0.resetsAt) },
            quota.week.map { String(localized: "semaine : \(Int(($0.used * 100).rounded())) %") },
        ].compactMap { $0 }
        if !parts.isEmpty {
            Text("Quota \(parts.joined(separator: " · "))")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity((quota.fiveHour?.used ?? 0) > 0.8 ? 0.8 : 0.4))
        }
    }

    private func reset(_ date: Date?) -> String {
        date.map { String(localized: " (jusqu'à \($0.formatted(date: .omitted, time: .shortened)))") } ?? ""
    }

    private func mood(_ sessions: [ClaudeCodeSession], now: Date) -> ClaudeMascot.Mood {
        let working = sessions.first { $0.state == .working }
        return ClaudeScreenSaverContent.mood(
            sessions, workingMood: working.map(monitor.mood(of:)), celebrating: monitor.isCelebrating, now: now)
    }

    /// Une session finie dont les tests ont échoué garde l'air inquiet.
    private func cardMood(_ session: ClaudeCodeSession) -> ClaudeMascot.Mood {
        if session.state == .done, session.testsPassed == false { return .worried }
        return monitor.mood(of: session)
    }

    /// Lente promenade de la scène (un tour en dix minutes), pour ne pas marquer l'écran.
    private func drift(at date: Date) -> CGSize {
        let t = date.timeIntervalSinceReferenceDate / 600 * 2 * .pi
        return CGSize(width: sin(t) * 50, height: sin(2 * t) * 30)
    }
}

private struct ScreenSaverSessionCard: View {
    @Environment(ClaudeNight.self) private var night
    let session: ClaudeCodeSession
    let mood: ClaudeMascot.Mood
    let now: Date

    private var waiting: Bool { session.state == .waiting }
    private var done: Bool { session.state == .done }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ClaudeMascot(mood: mood)
                    .frame(width: 34)
                Text(session.projectName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let fraction = session.contextFraction {
                    ProgressRing(fraction: fraction, tint: fraction > 0.8 ? .orange : .white.opacity(0.6), lineWidth: 3)
                        .frame(width: 18, height: 18)
                        .help("Contexte utilisé : \(Int((fraction * 100).rounded())) %")
                }
                status
            }

            Text(session.title ?? session.prompt ?? session.projectName)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)

            Text(detail)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(waiting ? Color.claude : .white.opacity(0.7))
                .lineLimit(2)

            if !session.plan.isEmpty { plan }

            if session.state == .working, session.activity.count > 1 { activityFeed }

            footer
        }
        .padding(20)
        .frame(maxWidth: 380, alignment: .leading)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(waiting ? Color.claude : .white.opacity(0.08), lineWidth: waiting ? 2 : 1)
                .opacity(waiting ? (Int(now.timeIntervalSinceReferenceDate) % 2 == 0 ? 1 : 0.4) : 1)
                .animation(.easeInOut(duration: 0.9), value: Int(now.timeIntervalSinceReferenceDate))
        }
    }

    private var detail: String {
        switch session.state {
        case .waiting: session.detail ?? String(localized: "T'attend")
        case .done: session.lastMessage.map { String($0.prefix(160)) } ?? String(localized: "Terminé")
        default: session.detail ?? String(localized: "Réfléchit…")
        }
    }

    private var status: some View {
        let (label, color): (String, Color) =
            switch session.state {
            case .waiting: (String(localized: "En attente"), .claude)
            case .done where session.failure != nil:
                (session.failure?.kind == .limit ? String(localized: "Limite atteinte") : String(localized: "Erreur"), .orange)
            case .done: (String(localized: "Terminé ✓"), .green)
            default:
                (
                    session.workStartedAt.map { ClaudeCodeSession.elapsed(since: $0, now: now) } ?? String(localized: "En cours"),
                    .white.opacity(0.7)
                )
            }
        return Text(label)
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
    }

    /// Le plan, centré sur la tâche en cours (six lignes au plus).
    private var plan: some View {
        let items = visiblePlan
        let progress = session.planProgress
        return VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .progressViewStyle(.linear)
                .tint(Color.claude)
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icon(item.status))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(item.status == .pending ? .white.opacity(0.3) : Color.claude)
                    Text(item.content)
                        .font(.system(size: 13, weight: item.status == .inProgress ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(item.status == .completed ? 0.4 : item.status == .inProgress ? 1 : 0.6))
                        .strikethrough(item.status == .completed, color: .white.opacity(0.3))
                        .lineLimit(1)
                }
            }
        }
        .animation(.smooth, value: session.plan)
    }

    /// Les actions précédentes, sous la ligne en cours (la plus récente en haut, puis de plus en plus pâles).
    private var activityFeed: some View {
        let previous = Array(session.activity.dropLast().suffix(3).reversed())
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(previous.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.4 - Double(index) * 0.1))
                    .lineLimit(1)
            }
        }
        .animation(.smooth, value: session.activity)
    }

    private var visiblePlan: [ClaudeCodeSession.PlanItem] {
        let plan = session.plan
        let limit = 6
        guard plan.count > limit else { return plan }
        let current = plan.firstIndex { $0.status != .completed } ?? plan.count - 1
        let start = min(max(current - 1, 0), plan.count - limit)
        return Array(plan[start..<start + limit])
    }

    private func icon(_ status: ClaudeCodeSession.PlanItem.Status) -> String {
        switch status {
        case .completed: "checkmark.circle.fill"
        case .inProgress: "circle.dotted.circle"
        case .pending: "circle"
        }
    }

    @ViewBuilder
    private var footer: some View {
        let agents = session.agents.filter(\.isRunning).count
        let queued = night.prompts(for: session.id).count
        let parts = [
            agents > 0 ? (agents == 1 ? String(localized: "1 agent") : String(localized: "\(agents) agents")) : nil,
            session.changeSummary,
            night.resumes[session.id].map { String(localized: "reprise \(ClaudeQuota.describe($0.date))") },
            queued > 0 ? String(localized: "\(queued) en attente") : nil,
        ].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}
