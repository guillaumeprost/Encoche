import Foundation

/// Ce qui change rarement chez ClickUp, gardé d'un lancement à l'autre pour éviter des appels à
/// l'API : le compte et ses espaces, les listes, les statuts de chaque liste, et le nom des
/// messages privés. Chaque partie a sa date et se relit quand elle est trop vieille.
struct ClickUpCache: Codable, Equatable {
    struct Account: Codable, Equatable {
        var userID: Int
        var userName: String?
        var teamIDs: [String]
        var members: [Int: String]
    }

    struct Dated<Value: Codable & Equatable>: Codable, Equatable {
        var value: Value
        var savedAt: Date
    }

    var account: Dated<Account>?
    var lists: Dated<[ClickUpList]>?
    var statuses: [String: Dated<[ClickUpListStatus]>] = [:]
    var chatNames: [String: Dated<String>] = [:]

    /// Le compte, les listes et les statuts : relus une fois par jour.
    static let lifetime: TimeInterval = 24 * 3600
    /// Les participants d'un message privé ne changent pas : une semaine.
    static let chatNameLifetime: TimeInterval = 7 * 24 * 3600

    static func isFresh<Value>(_ entry: Dated<Value>?, now: Date, lifetime: TimeInterval = lifetime) -> Bool {
        guard let entry else { return false }
        let age = now.timeIntervalSince(entry.savedAt)
        return age >= 0 && age < lifetime
    }

    func freshAccount(now: Date = Date()) -> Account? {
        Self.isFresh(account, now: now) ? account?.value : nil
    }

    func freshLists(now: Date = Date()) -> [ClickUpList]? {
        Self.isFresh(lists, now: now) ? lists?.value : nil
    }

    func freshStatuses(list: String, now: Date = Date()) -> [ClickUpListStatus]? {
        Self.isFresh(statuses[list], now: now) ? statuses[list]?.value : nil
    }

    func freshChatName(channel: String, now: Date = Date()) -> String? {
        Self.isFresh(chatNames[channel], now: now, lifetime: Self.chatNameLifetime) ? chatNames[channel]?.value : nil
    }

    // MARK: - Enregistrement

    private static let key = "clickUpCache"

    static func load(from defaults: UserDefaults = .standard) -> ClickUpCache {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ClickUpCache.self, from: $0) } ?? ClickUpCache()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
