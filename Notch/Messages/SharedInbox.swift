import Foundation

/// Conversations de Messenger et d'Instagram, que l'app maison `local.messenger.mac` lit dans ses pages
/// et range dans un fichier.
enum SharedInbox {
    static let bundleID = "local.messenger.mac"

    enum Service: String, CaseIterable, Sendable {
        case messenger, instagram
    }

    struct Contents: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            var id: String
            var title: String
            var preview: String
            /// Ancienneté écrite par le site (« 8 h ») : la date n'en est qu'une estimation.
            var age: String
            var date: Date
            var unread: Bool
            var isGroup: Bool
            /// Nom du fichier dans `avatars`.
            var avatar: String?
        }

        var signedIn: Bool
        var conversations: [Item]
    }

    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/\(bundleID)")
    static let file = folder.appendingPathComponent("conversations.json")

    /// Services connectés ; vide sans l'app.
    static func read(_ file: URL = file) -> [Service: Contents] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return decode(data)
    }

    static func decode(_ data: Data) -> [Service: Contents] {
        let services = (try? JSONDecoder().decode([String: Contents].self, from: data)) ?? [:]
        return services.reduce(into: [:]) { result, entry in
            guard let service = Service(rawValue: entry.key), entry.value.signedIn else { return }
            result[service] = entry.value
        }
    }

    /// Sans l'app, rien ne dit si un message a été lu depuis : plus rien n'est compté comme non lu.
    static func conversations(_ services: [Service: Contents], isRunning: Bool) -> [Conversation] {
        services.flatMap { service, contents in
            contents.conversations.compactMap { item in
                guard let title = Conversation.oneLine(item.title) else { return nil }
                return Conversation(
                    id: "\(service.rawValue):\(item.id)", bundleID: bundleID, title: title,
                    preview: isPresence(item.preview) ? "" : Conversation.oneLine(item.preview) ?? String(localized: "Message"),
                    date: item.date, dateLabel: item.age, unread: item.unread && isRunning ? 1 : 0,
                    avatar: AlertAvatar(name: title, isGroup: item.isGroup, imagePath: item.avatar.flatMap(avatarPath)),
                    service: service, url: url(service, id: item.id))
            }
        }
    }

    /// Instagram écrit parfois la présence (« Léa est en ligne ») à la place du dernier message.
    static func isPresence(_ preview: String) -> Bool {
        let text = Conversation.oneLine(preview)?.lowercased() ?? ""
        return text == "en ligne" || text == "active now" || [" est en ligne", " is active", " is online"].contains(where: text.hasSuffix)
            || text.wholeMatch(of: /\d+ (en ligne|active|online)( .{0,15})?/) != nil
            || ["en ligne il y a ", "actif il y a ", "active il y a "].contains(where: text.hasPrefix)
    }

    /// Un nom de fichier seulement, jamais un chemin qui sort du dossier.
    private static func avatarPath(_ name: String) -> String? {
        guard !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return folder.appendingPathComponent("avatars/\(name)").path
    }

    /// L'app s'ouvre sur cette conversation.
    static func url(_ service: Service, id: String) -> URL? {
        var components = URLComponents()
        components.scheme = "encoche-messenger"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "service", value: service.rawValue), URLQueryItem(name: "id", value: id)]
        return components.url
    }
}
