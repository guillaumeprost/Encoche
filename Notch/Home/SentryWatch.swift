import AppKit
import Observation

/// Un problème Sentry à regarder : apparu dans les dernières 24 h, ou qui repart en hausse.
struct SentryIssue: Identifiable, Equatable, Decodable {
    struct Project: Equatable, Decodable {
        let slug: String
        let name: String?
    }

    let id: String
    let shortID: String
    let title: String
    let culprit: String?
    let permalink: URL
    /// Événements depuis l'apparition du problème.
    let count: Int
    let firstSeen: Date?
    let lastSeen: Date?
    /// « new », « escalating », « ongoing », « regressed »…
    let substatus: String?
    let project: Project

    var isEscalating: Bool { substatus == "escalating" }

    private enum CodingKeys: String, CodingKey {
        case id, shortId, title, culprit, permalink, count, firstSeen, lastSeen, substatus, project
    }

    init(
        id: String, shortID: String, title: String, culprit: String? = nil, permalink: URL, count: Int,
        firstSeen: Date? = nil, lastSeen: Date? = nil, substatus: String? = nil, project: Project
    ) {
        self.id = id
        self.shortID = shortID
        self.title = title
        self.culprit = culprit
        self.permalink = permalink
        self.count = count
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.substatus = substatus
        self.project = project
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        shortID = (try? container.decode(String.self, forKey: .shortId)) ?? id
        title = try container.decode(String.self, forKey: .title)
        culprit = try? container.decode(String.self, forKey: .culprit)
        permalink = try container.decode(URL.self, forKey: .permalink)
        // Sentry donne le nombre d'événements en texte.
        if let text = try? container.decode(String.self, forKey: .count) {
            count = Int(text) ?? 0
        } else {
            count = (try? container.decode(Int.self, forKey: .count)) ?? 0
        }
        firstSeen = (try? container.decode(String.self, forKey: .firstSeen)).flatMap(SentryWatch.date(from:))
        lastSeen = (try? container.decode(String.self, forKey: .lastSeen)).flatMap(SentryWatch.date(from:))
        substatus = try? container.decode(String.self, forKey: .substatus)
        project = try container.decode(Project.self, forKey: .project)
    }
}

/// Surveille les organisations Sentry du jeton : les nouveaux problèmes et ceux en hausse vont dans « À suivre ».
@Observable
@MainActor
final class SentryWatch {
    enum State: Equatable {
        case idle, loading, ready
        case failed(String)
    }

    private struct Organization: Decodable {
        struct Links: Decodable { let regionUrl: String? }
        let slug: String
        let name: String?
        let links: Links?

        var regionURL: URL { links?.regionUrl.flatMap(URL.init(string:)) ?? SentryWatch.controlURL }
    }

    nonisolated static let controlURL = URL(string: "https://sentry.io")!
    nonisolated static let tokenPage = URL(string: "https://sentry.io/settings/account/api/auth-tokens/")!
    private nonisolated static let keychain = KeychainToken(service: "com.guillaumeprost.notch.sentry-token")
    /// Un relevé toutes les 5 minutes.
    private static let interval: TimeInterval = 300
    /// Pas plus de problèmes dans la pile : ce sont les plus fréquents.
    nonisolated static let limit = 3

    private(set) var hasToken = false
    private(set) var state: State = .idle
    private(set) var issues: [SentryIssue] = []
    /// Noms des organisations suivies, pour les réglages.
    private(set) var organizationNames: [String] = []

    @ObservationIgnored private var token: String?
    @ObservationIgnored private var organizations: [Organization] = []
    @ObservationIgnored private var periodicRefresh: PeriodicRefresh?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init() {
        Task { [weak self] in
            let saved = await Self.keychain.read()
            self?.tokenLoaded(saved)
        }
        periodicRefresh = PeriodicRefresh(every: Self.interval) { [weak self] in self?.refresh() }
    }

    private func tokenLoaded(_ saved: String?) {
        guard token == nil, let saved else { return }
        token = saved
        hasToken = true
        refresh()
    }

    func setToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            if !(await Self.keychain.save(trimmed)) { NSLog("[Encoche] Sentry token save failed") }
        }
        token = trimmed
        hasToken = true
        organizations = []
        cancelRefresh()
        refresh()
    }

    func removeToken() {
        cancelRefresh()
        Task { await Self.keychain.delete() }
        token = nil
        hasToken = false
        organizations = []
        organizationNames = []
        issues = []
        state = .idle
    }

    func openTokenPage() {
        NSWorkspace.shared.open(Self.tokenPage)
    }

    func refresh() {
        guard let token, refreshTask == nil else { return }
        if issues.isEmpty { state = .loading }
        refreshTask = Task { [weak self] in
            await self?.load(token: token)
            // Annulé : un relevé avec le nouveau jeton a pris la place.
            if !Task.isCancelled { self?.refreshTask = nil }
        }
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func load(token: String) async {
        do {
            if organizations.isEmpty {
                let found: [Organization] = try await get(
                    Self.controlURL.appending(path: "api/0/organizations/"), query: [.init(name: "member", value: "1")],
                    token: token)
                guard !Task.isCancelled else { return }
                organizations = found
                organizationNames = organizations.map { $0.name ?? $0.slug }
            }
            var fresh: [SentryIssue] = []
            var escalating: [SentryIssue] = []
            var failures: [any Error] = []
            for organization in organizations {
                let url = organization.regionURL.appending(path: "api/0/organizations/\(organization.slug)/issues/")
                // Une organisation inaccessible (SSO exigé…) ne cache pas les autres.
                do {
                    fresh += try await issues(url, query: "is:unresolved firstSeen:-24h", token: token)
                    escalating += try await issues(url, query: "is:unresolved is:escalating", token: token)
                } catch {
                    failures.append(error)
                }
            }
            guard !Task.isCancelled else { return }
            if let error = failures.first, failures.count == organizations.count { throw error }
            let picked = Self.pick(new: fresh, escalating: escalating)
            if picked != issues { issues = picked }
            state = .ready
        } catch {
            guard !Task.isCancelled else { return }
            // Les organisations seront relues au prochain essai (jeton changé, région déplacée…).
            organizations = []
            state = .failed(error.localizedDescription)
        }
    }

    private func issues(_ url: URL, query: String, token: String) async throws -> [SentryIssue] {
        try await get(
            url,
            query: [
                .init(name: "query", value: query), .init(name: "statsPeriod", value: "24h"),
                .init(name: "sort", value: "freq"), .init(name: "limit", value: "\(Self.limit)"),
            ], token: token)
    }

    private func get<T: Decodable>(_ url: URL, query: [URLQueryItem], token: String) async throws -> T {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw SentryError.badResponse }
        components.queryItems = query
        guard let url = components.url else { throw SentryError.badResponse }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw SentryError.unauthorized }
        guard (200..<300).contains(status) else { throw SentryError.http(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Les problèmes en hausse d'abord, puis les nouveaux, les plus fréquents en tête ; sans doublon.
    nonisolated static func pick(new: [SentryIssue], escalating: [SentryIssue], limit: Int = limit) -> [SentryIssue] {
        var seen = Set<String>()
        let ordered =
            escalating.sorted { $0.count > $1.count }
            + new.sorted { $0.count > $1.count }
        return Array(ordered.filter { seen.insert($0.id).inserted }.prefix(limit))
    }

    /// Dates de Sentry : ISO 8601, avec ou sans fraction de seconde (jusqu'à la microseconde).
    nonisolated static func date(from text: String) -> Date? {
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }
}

private enum SentryError: LocalizedError {
    case unauthorized, badResponse
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .unauthorized: String(localized: "Jeton refusé par Sentry")
        case .badResponse: String(localized: "Réponse de Sentry illisible")
        case .http(let status): String(localized: "Sentry a répondu \(status)")
        }
    }
}
