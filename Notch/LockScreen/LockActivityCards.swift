import SwiftUI

/// Activités en direct sur l'écran verrouillé, en cartes empilées sous l'horloge, comme sur
/// iPhone : minuteur, Claude Code, prochaine réunion, téléchargement.
struct LockActivitiesView: View {
    @Environment(LockScreenController.self) private var lock
    @Environment(AppSettings.self) private var settings
    @Environment(TimerController.self) private var timer
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(CalendarController.self) private var calendar
    @Environment(DownloadMonitor.self) private var downloads
    var body: some View {
        // Revue toutes les 15 s : temps écoulé, et sessions finies qui s'effacent.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let sessions = LockClaudeContent.sessions(
                claudeCode.sessions, showWorking: settings.showClaudeActivity, now: context.date)
            VStack(spacing: 10) {
                if settings.lockScreenActivities {
                    if timer.isActive { LockTimerCard() }
                    ForEach(sessions) { session in
                        LockClaudeCard(session: session, now: context.date)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }
                    if settings.showMeetingActivity, let meeting = calendar.upcomingMeeting { LockMeetingCard(meeting: meeting) }
                    if settings.showDownloadActivity, downloads.showsActivity { LockDownloadCard() }
                }
                Spacer(minLength: 0)
            }
            .animation(.snappy, value: sessions.map(\.id))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(lock.phase == .locked ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: lock.phase)
        .animation(.snappy, value: timer.isActive)
    }
}

/// Sessions Claude Code sur l'écran verrouillé : celles qui t'attendent, puis celles qui
/// travaillent, puis celles finies depuis peu.
enum LockClaudeContent {
    static let maxSessions = 2
    /// Une session finie reste affichée ce temps-là, avec « Terminé ».
    static let recentDone: TimeInterval = 5 * 60

    static func sessions(_ sessions: [ClaudeCodeSession], showWorking: Bool, now: Date = Date()) -> [ClaudeCodeSession] {
        func rank(_ session: ClaudeCodeSession) -> Int? {
            switch session.state {
            case .waiting: 0
            case .working where showWorking: 1
            case .done where showWorking && now.timeIntervalSince(session.updatedAt) < recentDone: 2
            default: nil
            }
        }
        let ranked: [(session: ClaudeCodeSession, rank: Int)] = sessions.compactMap { session in
            guard let rank = rank(session) else { return nil }
            return (session, rank)
        }
        let sorted = ranked.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.session.updatedAt > rhs.session.updatedAt
        }
        return sorted.prefix(maxSessions).map(\.session)
    }

    /// « depuis 12 min », « Terminé ✓ · tests ✓ »…
    static func status(_ session: ClaudeCodeSession, now: Date) -> String {
        switch session.state {
        case .done:
            let result =
                session.failure.map { $0.kind == .limit ? String(localized: "Limite atteinte") : String(localized: "Erreur") }
                ?? String(localized: "Terminé ✓")
            guard session.failure == nil, let tests = session.testsPassed else { return result }
            return tests ? String(localized: "\(result) · tests ✓") : String(localized: "\(result) · tests ✗")
        case .waiting:
            return String(localized: "depuis \(ClaudeCodeSession.elapsed(since: session.updatedAt, now: now))")
        default:
            return String(localized: "depuis \(ClaudeCodeSession.elapsed(since: session.workStartedAt ?? session.updatedAt, now: now))")
        }
    }
}

/// Lecteur de musique en bas de l'écran verrouillé, juste au-dessus de la photo de profil.
struct LockMusicArea: View {
    @Environment(LockScreenController.self) private var lock
    @Environment(AppSettings.self) private var settings
    @Environment(MusicController.self) private var music

    var body: some View {
        ZStack {
            if settings.lockScreenMusic, music.track != nil {
                LockMusicCard()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(lock.phase == .locked ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: lock.phase)
    }
}

/// Mise en page commune des cartes, sur un flou sombre arrondi.
private struct LockCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LockCardBackground(radius: 22))
    }
}

/// Flou sombre uni, aux coins arrondis. Le verre de macOS (`glassEffect`) dessine un liseré sombre
/// sur son contour, bien visible sur un fond d'écran clair.
struct LockCardBackground: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        // La fenêtre n'est jamais active sur l'écran verrouillé.
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.maskImage = Self.mask(radius: radius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    /// Rectangle arrondi étirable : seuls les coins gardent leur taille.
    private static func mask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private struct LockTimerCard: View {
    @Environment(TimerController.self) private var timer

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = timer.remaining(at: context.date)
            let tint = timer.tint(remaining: remaining)
            let seconds = Int(remaining.rounded(.up))
            LockCard {
                HStack(spacing: 14) {
                    ZStack {
                        ProgressRing(fraction: timer.fraction(at: context.date), tint: tint, lineWidth: 4)
                        Image(systemName: timer.isPaused ? "pause.fill" : timer.kind.symbol)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(tint)
                    }
                    .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(timer.isPaused ? String(localized: "\(timer.kind.label) · en pause") : timer.kind.label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                        Text(Clock.text(seconds))
                            .font(.system(size: 30, weight: .bold).monospacedDigit())
                            .foregroundStyle(tint)
                            .contentTransition(.numericText(countsDown: true))
                    }
                    Spacer(minLength: 0)
                }
            }
            .animation(.linear(duration: 1), value: seconds)
        }
    }
}

/// Session Claude Code : écran verrouillé et économiseur d'écran.
struct LockClaudeCard: View {
    let session: ClaudeCodeSession
    var now = Date()

    private var mood: ClaudeMascot.Mood {
        switch session.state {
        case .waiting: .waiting
        case .done where session.failure != nil || session.testsPassed == false: .worried
        case .done: .celebrating
        default: .working(tool: session.currentTool, compacting: session.detail == ClaudeActivity.compacting)
        }
    }

    private var statusColor: Color {
        switch session.state {
        case .waiting: .claude
        case .done where session.failure != nil || session.testsPassed == false: .orange
        case .done: .green
        default: .white.opacity(0.5)
        }
    }

    private var line: String {
        switch session.state {
        case .waiting: session.detail ?? String(localized: "T'attend")
        case .done: session.lastMessage ?? session.changeSummary ?? String(localized: "A terminé")
        default: session.detail ?? String(localized: "Réfléchit…")
        }
    }

    var body: some View {
        LockCard {
            HStack(spacing: 14) {
                ClaudeMascot(mood: mood)
                    .frame(width: 42)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(session.title ?? session.projectName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(LockClaudeContent.status(session, now: now))
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(statusColor)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    Text(line)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(session.state == .waiting ? Color.claude : .white.opacity(0.7))
                        .lineLimit(1)
                    if session.state != .done, let fraction = session.planFraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(Color.claude)
                            .controlSize(.small)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct LockMeetingCard: View {
    let meeting: CalendarEvent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            LockCard {
                HStack(spacing: 14) {
                    Image(systemName: meeting.meetingURL != nil ? "video.fill" : "calendar")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(meeting.color)
                        .frame(width: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(
                            "Dans \(MeetingCountdown.short(until: meeting.start, now: context.date)) · \(meeting.start.formatted(date: .omitted, time: .shortened))"
                        )
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct LockDownloadCard: View {
    @Environment(DownloadMonitor.self) private var downloads

    var body: some View {
        LockCard {
            HStack(spacing: 14) {
                ZStack {
                    ProgressRing(fraction: downloads.fraction, tint: .blue, lineWidth: 4)
                    Image(systemName: downloads.finishedName != nil ? "checkmark" : "arrow.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(downloads.finishedName != nil ? .green : .blue)
                }
                .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(downloads.finishedName ?? downloads.currentName ?? String(localized: "Téléchargement"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(
                        downloads.finishedName != nil
                            ? String(localized: "Terminé")
                            : downloads.fraction.map { String(localized: "\(Int(($0 * 100).rounded())) %") }
                                ?? String(localized: "En cours…")
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.blue)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
