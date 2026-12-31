import AppKit
import Observation

/// Un canal du chat ClickUp que je suis (canal, message privé ou de groupe).
struct ClickUpChannel: Identifiable, Equatable {
    let id: String
    var name: String
    /// « CHANNEL », « DM » ou « GROUP_DM ».
    let type: String
    let teamID: String
    /// Dernier message, quand ClickUp le donne.
    let latestActivity: Date?

    var isDirect: Bool { type == "DM" || type == "GROUP_DM" }
    var symbol: String { isDirect ? (type == "DM" ? "person.fill" : "person.2.fill") : "number" }
}

struct ClickUpMessage: Identifiable, Equatable {
    let id: String
    let text: String
    let authorID: Int?
    let date: Date?
    var replies: Int = 0
}

/// Le chat ClickUp (API v3) : mes canaux, les messages du canal ouvert, et répondre.
@Observable
@MainActor
final class ClickUpChat {
    @ObservationIgnored private let clickUp: ClickUpController

    private(set) var channels: [ClickUpChannel] = []
    private(set) var isLoading = false
    private(set) var error: String?
    /// Canal ouvert dans l'onglet.
    private(set) var selected: ClickUpChannel?
    private(set) var messages: [ClickUpMessage] = []
    /// Première lecture du canal ouvert faite : sans message, il est vraiment vide.
    private(set) var hasLoadedMessages = false
    private(set) var isSending = false
    var draft = ""
    /// Dernière visite de chaque canal, pour signaler les nouveaux messages.
    private var lastSeen: [String: Double] =
        UserDefaults.standard.dictionary(forKey: "clickUpChatSeen") as? [String: Double] ?? [:]
    {
        didSet { UserDefaults.standard.set(lastSeen, forKey: "clickUpChatSeen") }
    }
    @ObservationIgnored private var lastChannelsRefresh: Date?

    init(clickUp: ClickUpController) {
        self.clickUp = clickUp
    }

    // MARK: - Canaux

    /// Relit mes canaux ; avec `interval`, seulement si la dernière lecture est plus ancienne.
    func refreshChannels(unlessWithin interval: TimeInterval = 0) async {
        guard clickUp.hasToken, !isLoading else { return }
        // Espaces de travail pas encore lus : la relecture des tâches s'en charge, on réessaiera.
        guard !clickUp.teamIDs.isEmpty else {
            clickUp.refresh(unlessWithin: ClickUpController.minimumRefreshInterval)
            return
        }
        if let last = lastChannelsRefresh, Date().timeIntervalSince(last) < interval { return }
        lastChannelsRefresh = Date()
        isLoading = true
        defer { isLoading = false }
        do {
            var found: [ClickUpChannel] = []
            for team in clickUp.teamIDs {
                let json = try await clickUp.request(
                    "workspaces/\(team)/chat/channels", version: 3,
                    query: [
                        URLQueryItem(name: "is_follower", value: "true"),
                        URLQueryItem(name: "limit", value: "50"),
                    ])
                let items = json["data"] as? [[String: Any]] ?? json["channels"] as? [[String: Any]] ?? []
                found += items.compactMap { Self.makeChannel($0, team: team) }
            }
            // Les messages privés sans nom prennent celui des autres participants.
            // Gardés une semaine : les participants d'un message privé ne changent pas.
            for index in found.indices where found[index].isDirect && found[index].name.isEmpty {
                let id = found[index].id
                if let cached = clickUp.cachedChatName(id) {
                    found[index].name = cached
                } else if let names = try? await memberNames(of: found[index]), !names.isEmpty {
                    found[index].name = names
                    clickUp.cacheChatName(names, for: id)
                } else {
                    found[index].name = String(localized: "Message privé")
                }
            }
            let sorted = Self.sorted(found)
            if sorted != channels { channels = sorted }
            error = nil
        } catch {
            if channels.isEmpty { self.error = String(localized: "Chat : \(ClickUpController.describe(error))") }
            NSLog("[Encoche] ClickUp chat failed: \(error.localizedDescription)")
        }
    }

    private func memberNames(of channel: ClickUpChannel) async throws -> String {
        let json = try await clickUp.request(
            "workspaces/\(channel.teamID)/chat/channels/\(channel.id)/members", version: 3)
        let items = json["data"] as? [[String: Any]] ?? json["members"] as? [[String: Any]] ?? []
        let me = clickUp.userID
        return items.compactMap { member -> String? in
            let id = Self.int(member["id"])
            if let id, id == me { return nil }
            return member["username"] as? String ?? member["name"] as? String ?? id.flatMap { clickUp.members[$0] }
        }.joined(separator: ", ")
    }

    /// Un message est arrivé depuis ma dernière visite du canal.
    func hasNew(_ channel: ClickUpChannel) -> Bool {
        guard let latest = channel.latestActivity else { return false }
        guard let seen = lastSeen[channel.id] else { return Date().timeIntervalSince(latest) < 86_400 }
        return latest.timeIntervalSince1970 > seen
    }

    var newCount: Int { channels.filter(hasNew).count }

    // MARK: - Messages

    func open(_ channel: ClickUpChannel) {
        selected = channel
        messages = []
        hasLoadedMessages = false
        draft = ""
        markSeen(channel)
    }

    func close() {
        if let selected { markSeen(selected) }
        selected = nil
        messages = []
    }

    private func markSeen(_ channel: ClickUpChannel) {
        lastSeen[channel.id] = Date().timeIntervalSince1970
    }

    /// Les 30 derniers messages du canal ouvert, du plus ancien au plus récent.
    func loadMessages() async {
        guard let channel = selected else { return }
        do {
            let json = try await clickUp.request(
                "workspaces/\(channel.teamID)/chat/channels/\(channel.id)/messages", version: 3,
                query: [URLQueryItem(name: "limit", value: "30")])
            guard selected?.id == channel.id else { return }
            let items = json["data"] as? [[String: Any]] ?? json["messages"] as? [[String: Any]] ?? []
            let loaded = Self.chronological(items.compactMap(Self.makeMessage))
            if loaded != messages { messages = loaded }
            hasLoadedMessages = true
            markSeen(channel)
            error = nil
        } catch {
            if messages.isEmpty { self.error = String(localized: "Messages : \(ClickUpController.describe(error))") }
        }
    }

    /// Envoie le message tapé dans le canal ouvert ; il reste dans le champ si ClickUp refuse.
    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let channel = selected, !text.isEmpty, !isSending else { return }
        isSending = true
        defer { isSending = false }
        do {
            let json = try await clickUp.request(
                "workspaces/\(channel.teamID)/chat/channels/\(channel.id)/messages", version: 3, method: "POST",
                body: ["type": "message", "content": text, "content_format": "text/md"])
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
            let sent =
                Self.makeMessage(json["data"] as? [String: Any] ?? json)
                ?? ClickUpMessage(id: UUID().uuidString, text: text, authorID: clickUp.userID, date: Date())
            if selected?.id == channel.id, !messages.contains(where: { $0.id == sent.id }) { messages.append(sent) }
        } catch {
            clickUp.report("Message non envoyé", error)
        }
    }

    func authorName(_ id: Int?) -> String {
        guard let id else { return "" }
        if id == clickUp.userID { return String(localized: "Moi") }
        return clickUp.members[id] ?? String(localized: "Membre")
    }

    func isMine(_ message: ClickUpMessage) -> Bool {
        message.authorID != nil && message.authorID == clickUp.userID
    }

    func openInClickUp(_ channel: ClickUpChannel) {
        if let url = URL(string: "https://app.clickup.com/\(channel.teamID)/chat/r/\(channel.id)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Logique (testée)

    nonisolated static func makeChannel(_ json: [String: Any], team: String) -> ClickUpChannel? {
        guard let id = json["id"] as? String else { return nil }
        if json["archived"] as? Bool == true { return nil }
        let latest = ["latest_comment_at", "last_message_at", "updated_at"].lazy.compactMap { date(json[$0]) }.first
        return ClickUpChannel(
            id: id, name: (json["name"] as? String ?? "").trimmingCharacters(in: .whitespaces),
            type: json["type"] as? String ?? "CHANNEL", teamID: json["workspace_id"] as? String ?? team,
            latestActivity: latest)
    }

    nonisolated static func makeMessage(_ json: [String: Any]) -> ClickUpMessage? {
        guard let id = (json["id"] as? String) ?? (json["id"] as? Int).map(String.init),
            let content = json["content"] as? String,
            !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        if let type = json["type"] as? String, type != "message" { return nil }
        return ClickUpMessage(
            id: id, text: content.trimmingCharacters(in: .whitespacesAndNewlines), authorID: int(json["user_id"]),
            date: date(json["date"]), replies: int(json["replies_count"]) ?? (json["has_replies"] as? Bool == true ? 1 : 0))
    }

    /// Les plus récents d'abord ; sans date d'activité, par nom.
    nonisolated static func sorted(_ channels: [ClickUpChannel]) -> [ClickUpChannel] {
        channels.sorted { a, b in
            switch (a.latestActivity, b.latestActivity) {
            case (let da?, let db?): return da > db
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }

    nonisolated static func chronological(_ messages: [ClickUpMessage]) -> [ClickUpMessage] {
        messages.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    /// Une date en millisecondes, en nombre ou en texte.
    nonisolated static func date(_ value: Any?) -> Date? {
        let millis = (value as? Double) ?? (value as? Int).map(Double.init) ?? (value as? String).flatMap(Double.init)
        return millis.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    nonisolated static func int(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? String).flatMap(Int.init)
    }
}
