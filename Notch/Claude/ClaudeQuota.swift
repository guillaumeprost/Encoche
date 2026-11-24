import Foundation
import Observation
import SwiftUI

/// Quotas de l'abonnement Claude (5 heures et semaine), comme dans l'app Claude et Claude Code.
///
/// Anthropic les fournit à partir de la connexion de Claude Code, rangée dans le trousseau
/// (« Claude Code-credentials »). Encoche la lit comme Claude Code, avec l'outil `security`, et
/// l'envoie seulement à `api.anthropic.com`. Rien n'est enregistré ni affiché.
/// Ce service n'est pas documenté publiquement : en cas d'échec, l'anneau disparaît.
@Observable
@MainActor
final class ClaudeQuota {
    struct Limit: Equatable, Codable {
        /// Part utilisée, entre 0 et 1.
        let used: Double
        let resetsAt: Date?
    }

    private(set) var fiveHour: Limit?
    private(set) var week: Limit?
    /// Pourquoi la dernière lecture a échoué (affiché dans le détail des quotas), `nil` si elle a réussi.
    private(set) var failure: String?
    /// Dernière lecture réussie : les quotas affichés peuvent dater un peu (service limité).
    private(set) var updatedAt: Date?

    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var isRefreshing = false
    /// Le service a refusé (429) : pas de nouvelle demande avant cette date.
    @ObservationIgnored private var retryAt: Date?
    /// Attente après un refus sans délai indiqué, doublée à chaque refus (5 min à 1 h).
    @ObservationIgnored private var backoff: TimeInterval = 300

    /// Le service limite vite les demandes, partagées avec Claude Code : au plus une toutes les 3 minutes.
    nonisolated static let minimumInterval: TimeInterval = 180
    private static let cacheKey = "claudeQuotaCache"

    private struct Cache: Codable {
        let fiveHour: Limit?
        let week: Limit?
        let updatedAt: Date
    }

    /// Reprend les derniers quotas lus, pour les afficher tout de suite au lancement.
    init() {
        guard let data = UserDefaults.standard.data(forKey: Self.cacheKey),
            let cache = try? JSONDecoder().decode(Cache.self, from: data)
        else { return }
        // Une limite déjà réinitialisée depuis ne veut plus rien dire.
        func fresh(_ limit: Limit?) -> Limit? {
            guard let limit else { return nil }
            return (limit.resetsAt ?? .distantFuture) > Date() ? limit : nil
        }
        fiveHour = fresh(cache.fiveHour)
        week = fresh(cache.week)
        updatedAt = cache.updatedAt
    }

    /// Pour prévenir dans l'encoche quand un quota approche de sa limite.
    @ObservationIgnored var alerts: AlertCenter?
    /// Seuils d'alerte, en part utilisée.
    nonisolated static let thresholds: [Double] = [0.8, 0.95]
    /// Dernier seuil signalé par quota, pour sa période en cours (date de réinitialisation).
    @ObservationIgnored private var alerted: [String: (period: Date?, level: Double)] = [:]
    @ObservationIgnored private var watchTimer: Timer?

    /// Relit les quotas toutes les 5 minutes tant que Claude Code est utilisé, pour prévenir
    /// même quand l'onglet Claude n'est pas ouvert.
    func watch(while isActive: @escaping @MainActor () -> Bool) {
        watchTimer?.invalidate()
        watchTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if isActive() { self?.refresh() }
            }
        }
    }

    /// Relit les quotas (au plus toutes les 3 minutes, et pas pendant l'attente après un refus).
    func refresh() {
        let now = Date()
        guard !isRefreshing, lastRefresh.map({ now.timeIntervalSince($0) > Self.minimumInterval }) ?? true,
            retryAt.map({ now >= $0 }) ?? true
        else { return }
        isRefreshing = true
        lastRefresh = Date()
        Task {
            switch await Self.fetch() {
            case .success(let limits):
                fiveHour = limits.fiveHour
                week = limits.week
                failure = limits.fiveHour == nil && limits.week == nil ? "Réponse sans quota" : nil
                updatedAt = Date()
                retryAt = nil
                backoff = 300
                saveCache()
                checkThresholds()
            case .failure(let error):
                failure = error.message
                if error.isRateLimited {
                    let delay = error.retryAfter ?? backoff
                    backoff = min(backoff * 2, 3600)
                    let retry = Date().addingTimeInterval(delay)
                    retryAt = retry
                    failure = "Anthropic limite les demandes : nouvel essai \(Self.describe(retry))"
                }
                NSLog("[Encoche] Claude quota unavailable: %@", error.message)
            }
            isRefreshing = false
        }
    }

    // MARK: - Alertes

    /// Plus haut seuil franchi (`nil` sous le premier).
    nonisolated static func level(for used: Double) -> Double? {
        thresholds.last { used >= $0 }
    }

    /// Prévient une fois par seuil et par période (le compteur repart à la réinitialisation).
    func checkThresholds() {
        for (key, title, limit) in [("five_hour", "Quota de 5 heures", fiveHour), ("week", "Quota hebdomadaire", week)] {
            guard let limit, let level = Self.level(for: limit.used) else { continue }
            let previous = alerted[key]
            // Même période et seuil déjà signalé (la date de réinitialisation bouge de quelques secondes).
            if let previous, previous.level >= level,
                abs((previous.period ?? .distantPast).timeIntervalSince(limit.resetsAt ?? .distantPast)) < 600
            {
                continue
            }
            alerted[key] = (limit.resetsAt, level)
            var body = "\(Int((limit.used * 100).rounded())) % utilisés"
            if let reset = limit.resetsAt { body += " · réinitialisation \(Self.describe(reset))" }
            alerts?.post(
                NotchAlert(
                    icon: .symbol("gauge.with.dots.needle.67percent", level >= 0.95 ? .red : .orange),
                    source: "Claude",
                    title: "\(title) presque atteint",
                    body: body
                ))
        }
    }

    /// « à 18:30 » aujourd'hui, « le jeu. 09:00 » sinon.
    nonisolated static func describe(_ reset: Date) -> String {
        Calendar.current.isDateInToday(reset)
            ? "à \(reset.formatted(date: .omitted, time: .shortened))"
            : "le \(reset.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }

    private func saveCache() {
        guard let updatedAt,
            let data = try? JSONEncoder().encode(Cache(fiveHour: fiveHour, week: week, updatedAt: updatedAt))
        else { return }
        UserDefaults.standard.set(data, forKey: Self.cacheKey)
    }

    /// Pour les tests : quotas lus sans passer par le service.
    func set(fiveHour: Limit?, week: Limit?) {
        self.fiveHour = fiveHour
        self.week = week
    }

    // MARK: - Lecture

    struct FetchError: Error {
        let message: String
        var isRateLimited = false
        /// Délai demandé par le service (en-tête `Retry-After`), en secondes.
        var retryAfter: TimeInterval?
    }

    private nonisolated static func fetch() async -> Result<(fiveHour: Limit?, week: Limit?), FetchError> {
        let token: String
        switch await accessToken() {
        case .success(let value): token = value
        case .failure(let error): return .failure(error)
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 10)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return .failure(FetchError(message: "Pas de réponse d'Anthropic (\(error.localizedDescription))"))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        switch status {
        case 200: break
        case 401, 403:
            return .failure(FetchError(message: "Connexion de Claude Code refusée (\(status)) : elle a sans doute expiré"))
        case 429:
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            return .failure(FetchError(message: "Trop de demandes (429)", isRateLimited: true, retryAfter: retryAfter))
        default: return .failure(FetchError(message: "Erreur \(status) d'Anthropic"))
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(FetchError(message: "Réponse illisible"))
        }
        return .success((limit(root["five_hour"]), limit(root["seven_day"])))
    }

    nonisolated static func limit(_ value: Any?) -> Limit? {
        guard let entry = value as? [String: Any] else { return nil }
        let percent = (entry["utilization"] as? Double) ?? (entry["used_percentage"] as? Double)
        guard let percent else { return nil }
        var resetsAt: Date?
        if let text = entry["resets_at"] as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            resetsAt = formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
        } else if let seconds = entry["resets_at"] as? Double {
            resetsAt = Date(timeIntervalSince1970: seconds)
        }
        return Limit(used: min(max(percent / 100, 0), 1), resetsAt: resetsAt)
    }

    /// Jeton de la connexion de Claude Code, lu dans le trousseau avec l'outil `security`.
    /// C'est lui qu'utilise Claude Code : il y a déjà accès, et macOS ne redemande donc pas
    /// d'autorisation quand Claude Code renouvelle sa connexion (ce qui réécrit l'élément).
    private nonisolated static func accessToken() async -> Result<String, FetchError> {
        guard
            let output = await ProcessRunner.run(
                "/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
            ), output.status == 0
        else {
            NSLog("[Encoche] Claude credentials not readable")
            return .failure(FetchError(message: "Connexion de Claude Code introuvable dans le trousseau"))
        }
        guard
            let root = try? JSONSerialization.jsonObject(with: Data(output.text.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
                as? [String: Any],
            let oauth = root["claudeAiOauth"] as? [String: Any],
            let token = oauth["accessToken"] as? String
        else {
            NSLog("[Encoche] Claude credentials not readable")
            return .failure(FetchError(message: "Connexion de Claude Code illisible"))
        }
        // Expiration en millisecondes (0 : sans expiration) ; Claude Code la renouvelle quand il s’en sert.
        if let expires = oauth["expiresAt"] as? Double, expires > 0, Date(timeIntervalSince1970: expires / 1000) < Date() {
            let date = Date(timeIntervalSince1970: expires / 1000).formatted(date: .abbreviated, time: .shortened)
            return .failure(FetchError(message: "Connexion de Claude Code expirée depuis le \(date)"))
        }
        return .success(token)
    }
}

/// Petit anneau du quota hebdomadaire, à droite du champ de l'onglet Claude ; le survol détaille.
struct ClaudeQuotaRing: View {
    @Environment(ClaudeQuota.self) private var quota

    var body: some View {
        // Toujours présente (même vide) pour que le chargement se déclenche à l'affichage.
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if let week = quota.week {
                ProgressRing(fraction: max(week.used, 0.02), tint: tint(week.used), lineWidth: 2.5)
                    .frame(width: 18, height: 18)
                    .padding(6)
                    .contentShape(Rectangle())
                    .help(details)
                    .transition(.opacity)
            }
        }
        .onAppear { quota.refresh() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                quota.refresh()
            }
        }
    }

    private func tint(_ used: Double) -> Color {
        used >= 0.9 ? .red : used >= 0.75 ? .orange : .claude
    }

    private var details: String {
        func line(_ title: String, _ limit: ClaudeQuota.Limit?) -> String? {
            guard let limit else { return nil }
            var text = "\(title) : \(Int((limit.used * 100).rounded())) %"
            if let reset = limit.resetsAt { text += " · réinitialisation \(ClaudeQuota.describe(reset))" }
            return text
        }
        return [line("Hebdomadaire", quota.week), line("5 heures", quota.fiveHour)].compactMap { $0 }.joined(separator: "\n")
    }
}

/// Détail des quotas, à la place de la session dans l'onglet Claude (clic sur l'anneau) :
/// les deux limites de l'abonnement en grand, et la consommation de tokens à côté.
struct ClaudeQuotaPanel: View {
    let close: () -> Void
    @Environment(ClaudeQuota.self) private var quota
    @Environment(ClaudeUsage.self) private var usage

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            if quota.fiveHour != nil || quota.week != nil {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 20) {
                        LimitCard(title: "Session de 5 heures", limit: quota.fiveHour)
                        LimitCard(title: "Semaine", limit: quota.week)
                    }
                    Spacer(minLength: 0)
                    // Les quotas affichés peuvent dater : depuis quand, et pourquoi pas plus récents.
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(statusLine(now: context.date))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Quotas indisponibles", systemImage: "gauge.with.dots.needle.0percent")
                        .font(.system(size: 13, weight: .semibold))
                    if let failure = quota.failure {
                        Text(failure)
                            .font(.system(size: 11, weight: .medium))
                    }
                    Text("Encoche lit les quotas avec la connexion de Claude Code du Terminal (commande claude).")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle()
                .fill(.primary.opacity(0.12))
                .frame(width: 1)
                .padding(.vertical, 4)
            usageColumn
                .frame(width: 190)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(.primary.opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Revenir à la session")
            .offset(x: 4, y: -4)
        }
        .onAppear {
            quota.refresh()
            usage.refresh()
        }
    }

    /// « Mis à jour il y a 4 min · Anthropic limite les demandes… ».
    private func statusLine(now: Date) -> String {
        var parts: [String] = []
        if let updated = quota.updatedAt {
            let minutes = Int(now.timeIntervalSince(updated) / 60)
            parts.append(
                minutes < 1
                    ? "Mis à jour à l'instant"
                    : minutes < 60
                        ? "Mis à jour il y a \(minutes) min"
                        : "Mis à jour à \(updated.formatted(date: .omitted, time: .shortened))")
        }
        if let failure = quota.failure { parts.append(failure) }
        return parts.joined(separator: " · ")
    }

    /// Tokens consommés (lus dans les transcriptions de Claude Code), et les plus gros projets.
    private var usageColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tokens")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                stat(usage.today.total, "aujourd'hui")
                stat(usage.week.total, "7 jours")
            }
            let projects = usage.weekByProject.prefix(3).filter { $0.totals.total > 0 }
            if !projects.isEmpty, usage.week.total > 0 {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(projects, id: \.name) { project in
                        let share = Double(project.totals.total) / Double(usage.week.total)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(project.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text("\(Int((share * 100).rounded())) %")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            Bar(fraction: share, tint: .primary.opacity(0.45), height: 3)
                        }
                    }
                }
            }
        }
    }

    private func stat(_ tokens: Int, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(usage.isLoaded ? ClaudeUsage.format(tokens) : "…")
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    /// Une limite : la part utilisée en grand, sa jauge, et quand elle repart à zéro.
    private struct LimitCard: View {
        let title: String
        let limit: ClaudeQuota.Limit?

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let limit {
                    HStack(alignment: .center, spacing: 10) {
                        // Petit rond qui se remplit comme un camembert.
                        FillingCircle(fraction: limit.used, tint: tint(limit.used))
                            .frame(width: 28, height: 28)
                        Text("\(Int((limit.used * 100).rounded())) %")
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(tint(limit.used))
                            .contentTransition(.numericText())
                        Text("utilisés")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if let reset = limit.resetsAt {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Label(resetText(reset, now: context.date), systemImage: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text("Indisponible")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.snappy, value: limit)
        }

        private func tint(_ used: Double) -> Color {
            used >= 0.9 ? .red : used >= 0.75 ? .orange : .claude
        }

        /// « Repart à zéro à 18:30 · dans 2 h 10 ».
        private func resetText(_ reset: Date, now: Date) -> String {
            let seconds = max(Int(reset.timeIntervalSince(now)), 0)
            let days = seconds / 86_400
            let hours = seconds % 86_400 / 3_600
            let minutes = seconds % 3_600 / 60
            let remaining =
                days > 0 ? "\(days) j \(hours) h" : hours > 0 ? "\(hours) h \(String(format: "%02d", minutes))" : "\(max(minutes, 1)) min"
            return "Repart à zéro \(ClaudeQuota.describe(reset)) · dans \(remaining)"
        }
    }

    /// Rond qui se remplit depuis midi, dans le sens des aiguilles d'une montre.
    private struct FillingCircle: View {
        let fraction: Double
        let tint: Color

        var body: some View {
            ZStack {
                Circle().fill(tint.opacity(0.18))
                PieSlice(fraction: min(max(fraction, 0), 1))
                    .fill(tint)
                Circle().strokeBorder(tint.opacity(0.6), lineWidth: 1.5)
            }
            .animation(.snappy, value: fraction)
        }
    }

    private struct PieSlice: Shape {
        var fraction: Double

        var animatableData: Double {
            get { fraction }
            set { fraction = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            var path = Path()
            guard fraction > 0 else { return path }
            path.move(to: center)
            path.addArc(
                center: center, radius: min(rect.width, rect.height) / 2,
                startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
            path.closeSubpath()
            return path
        }
    }

    /// Jauge horizontale arrondie.
    private struct Bar: View {
        let fraction: Double
        let tint: Color
        let height: CGFloat

        var body: some View {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.1))
                    Capsule().fill(tint)
                        .frame(width: max(geometry.size.width * min(max(fraction, 0), 1), height))
                }
            }
            .frame(height: height)
        }
    }
}
