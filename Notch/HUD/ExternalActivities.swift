import AppKit
import Observation
import SwiftUI

/// Activités en direct envoyées par d'autres programmes (build, tests, déploiement, export…)
/// sur le serveur local d'Encoche : `POST http://127.0.0.1:47823/activity`.
///
/// ```json
/// {"id": "build", "title": "Build Xcode", "symbol": "hammer.fill", "color": "orange",
///  "progress": 0.4, "detail": "Compilation", "state": "running", "url": "https://…"}
/// ```
/// `state` : `running` (par défaut), `done`, `failed` ou `end` (retire l'activité sans rien dire).
/// Une activité terminée montre ✓ ou ✗ quelques secondes et laisse une notification.
/// Sans nouvelle depuis `ttl` secondes (10 minutes par défaut), elle s'en va seule.
@Observable
@MainActor
final class ExternalActivities {
    struct Activity: Identifiable, Equatable {
        enum State: String { case running, done, failed }

        let id: String
        var title: String
        var symbol: String
        var colorName: String
        var progress: Double?
        var detail: String?
        var state: State
        var url: URL?
        var started: Date
        var updated: Date
        var ttl: TimeInterval

        var color: Color { ExternalActivities.color(named: colorName) }
    }

    /// Activités en cours, la plus récemment mise à jour d'abord.
    private(set) var activities: [Activity] = [] {
        didSet { updateTimer() }
    }
    var current: Activity? { activities.first }

    @ObservationIgnored var alerts: AlertCenter?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let startsTimer: Bool
    /// Durée d'affichage de ✓ ou ✗ avant que l'activité ne parte.
    nonisolated static let finishedDisplay: TimeInterval = 4
    nonisolated static let maxActivities = 8

    init(startsTimer: Bool = true) {
        self.startsTimer = startsTimer
    }

    /// Chaque seconde, tant qu'il y a une activité.
    private func updateTimer() {
        if activities.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if startsTimer, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.expire() }
            }
        }
    }

    /// Requête reçue sur `/activity`. Renvoie un message d'erreur pour le client, ou `nil`.
    @discardableResult
    func handle(_ json: [String: Any], now: Date = Date()) -> String? {
        guard let id = (json["id"] as? String).map(Self.clean(_:)), !id.isEmpty else { return "id manquant" }
        let stateName = (json["state"] as? String)?.lowercased() ?? "running"
        if stateName == "end" || stateName == "remove" {
            activities.removeAll { $0.id == id }
            return nil
        }
        guard let state = Activity.State(rawValue: stateName) else { return "state inconnu : \(stateName)" }

        let existing = activities.first { $0.id == id }
        let title = (json["title"] as? String).map(Self.clean(_:)).flatMap { $0.isEmpty ? nil : $0 }
        guard let title = title ?? existing?.title else { return "title manquant" }
        var activity =
            existing
            ?? Activity(
                id: id, title: title, symbol: "bolt.fill", colorName: "blue", progress: nil, detail: nil,
                state: .running, url: nil, started: now, updated: now, ttl: 600)
        activity.title = title
        if let symbol = json["symbol"] as? String, NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil {
            activity.symbol = symbol
        }
        if let color = json["color"] as? String { activity.colorName = color.lowercased() }
        if let progress = (json["progress"] as? NSNumber)?.doubleValue { activity.progress = min(max(progress, 0), 1) }
        if json["progress"] is NSNull { activity.progress = nil }
        if let detail = json["detail"] as? String { activity.detail = Self.clean(detail).isEmpty ? nil : Self.clean(detail) }
        if let link = json["url"] as? String { activity.url = Self.safeURL(link) }
        if let ttl = (json["ttl"] as? NSNumber)?.doubleValue { activity.ttl = min(max(ttl, 5), 24 * 3600) }
        activity.state = state
        activity.updated = now
        if state != .running, existing?.state == .running || existing == nil { finished(activity) }

        activities.removeAll { $0.id == id }
        activities.insert(activity, at: 0)
        if activities.count > Self.maxActivities { activities.removeLast(activities.count - Self.maxActivities) }
        return nil
    }

    /// Un clic sur l'activité ouvre son lien ; `false` si elle n'en a pas.
    func openCurrentLink() -> Bool {
        guard let url = current?.url else { return false }
        return NSWorkspace.shared.open(url)
    }

    func expire(now: Date = Date()) {
        let kept = activities.filter { activity in
            let age = now.timeIntervalSince(activity.updated)
            return activity.state == .running ? age < activity.ttl : age < Self.finishedDisplay
        }
        if kept.count != activities.count { activities = kept }
    }

    private func finished(_ activity: Activity) {
        let failed = activity.state == .failed
        let elapsed = Self.duration(activity.updated.timeIntervalSince(activity.started))
        let summary = failed ? String(localized: "Échec") : String(localized: "Terminé")
        alerts?.post(
            NotchAlert(
                icon: .symbol(failed ? "xmark.circle.fill" : "checkmark.circle.fill", failed ? .red : .green),
                source: String(localized: "Activité"),
                title: activity.title,
                body: [activity.detail, elapsed.isEmpty ? summary : String(localized: "\(summary) en \(elapsed)")]
                    .compactMap { $0 }.joined(separator: " · "),
                action: activity.url.map { .openURL($0) }
            ))
    }

    // MARK: - Outils

    /// Texte sur une ligne, sans caractères de contrôle, et pas trop long.
    nonisolated static func clean(_ text: String) -> String {
        let line = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(line)).trimmingCharacters(in: .whitespaces).prefix(80).description
    }

    /// Seuls les liens web et les fichiers locaux s'ouvrent d'un clic (pas de schéma d'app).
    nonisolated static func safeURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
        return ["http", "https", "file"].contains(scheme) ? url : nil
    }

    nonisolated static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 1 { return "" }
        if total < 60 { return String(localized: "\(total) s") }
        if total < 3600 { return String(localized: "\(total / 60) min \(String(format: "%02d", total % 60)) s") }
        return String(localized: "\(total / 3600) h \(String(format: "%02d", (total % 3600) / 60))")
    }

    nonisolated static func color(named name: String) -> Color {
        switch name {
        case "green": .green
        case "orange": .orange
        case "red": .red
        case "purple": .purple
        case "pink": .pink
        case "yellow": .yellow
        case "teal", "cyan": .teal
        case "gray", "grey": .gray
        case "white": .white
        default: .blue
        }
    }
}

/// Activité envoyée par un programme, autour de l'encoche repliée : son icône (ou l'anneau de
/// progression) à gauche, le pourcentage, ✓ ou ✗ à droite.
struct CollapsedExternalView: View {
    @Environment(ExternalActivities.self) private var external
    let slotWidth: CGFloat

    var body: some View {
        if let activity = external.current {
            CollapsedActivityLayout(slotWidth: slotWidth) {
                ExternalActivityIcon(activity: activity, size: 15)
            } trailing: {
                Group {
                    switch activity.state {
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    case .running:
                        if let progress = activity.progress {
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .contentTransition(.numericText())
                                .foregroundStyle(.white)
                                .padding(.trailing, 4)
                                .minimumScaleFactor(0.8)
                                .lineLimit(1)
                        } else {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(Self.elapsed(since: activity.started, now: context.date))
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                                    .minimumScaleFactor(0.7)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .font(.system(size: 14))
                .transition(.scale.combined(with: .opacity))
            }
            .animation(.snappy, value: activity.state)
            .help([activity.title, activity.detail].compactMap { $0 }.joined(separator: " · "))
        }
    }

    /// « 42s », « 3:05 », « 1h02 » : tient dans la case à droite de l'encoche.
    static func elapsed(since start: Date, now: Date) -> String {
        let total = max(Int(now.timeIntervalSince(start)), 0)
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60):\(String(format: "%02d", total % 60))" }
        return "\(total / 3600)h\(String(format: "%02d", (total % 3600) / 60))"
    }
}

struct ExternalActivityIcon: View {
    let activity: ExternalActivities.Activity
    let size: CGFloat

    var body: some View {
        ZStack {
            if activity.state == .running {
                ProgressRing(fraction: activity.progress, tint: activity.color)
                    .frame(width: size, height: size)
            }
            Image(systemName: activity.symbol)
                .font(.system(size: activity.state == .running ? size * 0.45 : size * 0.85, weight: .bold))
                .foregroundStyle(activity.color)
        }
        .frame(width: size + 2, height: size + 2)
    }
}
