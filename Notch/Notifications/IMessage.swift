import AppKit
import Observation
import SQLite3
import SwiftUI

/// Messages (iMessage, SMS) dans l'encoche : messages de groupe lisibles, réponse rapide
/// envoyée sans quitter l'app en cours, conversation ouverte d'un clic, messages non lus.
///
/// La notification (bannière, ou base de macOS) dit qu'un message est arrivé ; la base de Messages
/// (`~/Library/Messages/chat.db`, même accès complet au disque) dit de quelle conversation
/// il vient. La réponse part par AppleScript, groupes compris.
@Observable
@MainActor
final class IMessage {
    nonisolated static let bundleID = "com.apple.MobileSMS"

    /// Messages non lus : la pastille de l'app, que macOS enregistre (0 si inconnue).
    var unread = 0

    // MARK: - Conversations

    /// Conversation d'un message reçu, lue dans la base de Messages.
    struct Chat: Equatable, Sendable {
        /// Identifiant de la conversation pour AppleScript (`any;-;+33…`, `any;+;chat…`).
        var guid: String
        /// Correspondant (`+33…`, adresse e-mail) ou `chat…` pour un groupe.
        var identifier: String
        /// Nom donné au groupe, s'il en a un.
        var name: String?
        var isGroup: Bool
        /// Qui a écrit ce message (`+33…`, adresse e-mail).
        var sender: String?
        /// Texte du message.
        var text: String?
        /// Réaction à un message (« Loved “…” »), pas un message.
        var isReaction = false
        /// Photo, vidéo ou vocal joint au message.
        var media: AlertMedia?
    }

    nonisolated static let chatDatabaseURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Messages/chat.db")

    /// Conversation du message notifié : par l'identifiant de fil de la notification, sinon
    /// par le texte, parmi les messages reçus ces 5 dernières minutes. `nil` si rien ne
    /// correspond sûrement (on ne répond jamais à une conversation devinée).
    nonisolated static func findChat(
        thread: String?, text: String?, sender: String?, inGroup: Bool, at date: Date = Date()
    ) -> Chat? {
        pick(recentIncoming(at: date), thread: thread, text: text, sender: sender, inGroup: inGroup, names: ContactPhotos.names)
    }

    /// Conversation d'un message que macOS n'a montré que résumé : le dernier reçu dans la minute,
    /// si Contacts confirme que son expéditeur porte bien ce nom.
    ///
    /// `inGroup` : la bannière porte un sous-titre, donc vient d'un groupe ; `nil` si on ne sait pas.
    static func findSummarizedChat(
        sender: String?, inGroup: Bool? = nil, at date: Date = Date(), withMedia: Bool = false
    ) -> Chat? {
        guard let sender = sender.map(WhatsApp.clean), !sender.isEmpty else { return nil }
        let recent = recentIncoming(at: date, within: 60).filter {
            !$0.isReaction && (!withMedia || $0.media != nil) && (inGroup == nil || inGroup == $0.isGroup)
        }
        return recent.first { chat in chat.sender.map { ContactPhotos.names(for: $0).contains(sender) } ?? false }
    }

    /// Choisit la conversation parmi les messages reçus récents (du plus récent au plus ancien).
    /// `names` donne les noms des Contacts d'un numéro ou d'un e-mail.
    nonisolated static func pick(
        _ candidates: [Chat], thread: String?, text: String?, sender: String? = nil, inGroup: Bool = false,
        names: (String) -> [String] = { _ in [] }
    ) -> Chat? {
        if let thread = thread.map(WhatsApp.clean), !thread.isEmpty,
            let chat = candidates.first(where: { $0.guid == thread || $0.identifier == thread || $0.guid.hasSuffix(";" + thread) })
        {
            return chat
        }
        guard let text = text.map(WhatsApp.clean), !text.isEmpty else { return nil }
        let normalized = normalize(text)
        // Le même texte (« Ok ») peut venir de plusieurs personnes : l'expéditeur les départage.
        func certain(_ matches: [Chat]) -> Chat? { only(matches, from: sender, inGroup: inGroup, names: names) }
        let same = candidates.filter { $0.text.map(normalize) == normalized }
        if !same.isEmpty { return certain(same) }
        // Réaction : la notification est traduite, la base non ; le message cité les relie.
        if let quote = quoted(normalized) {
            let reactions = candidates.filter {
                $0.isReaction && $0.text.map(normalize).flatMap(quoted).map { sameQuote($0, quote) } == true
            }
            if !reactions.isEmpty { return certain(reactions) }
        }
        // Notification tronquée (« … ») : le début du message suffit s'il est assez long.
        let start = normalized.hasSuffix("…") ? String(normalized.dropLast()) : normalized
        guard start.count >= 12 else { return nil }
        return certain(candidates.filter { $0.text.map(normalize)?.hasPrefix(start) == true })
    }

    /// La seule conversation possible parmi celles qui portent le bon texte ; `nil` dans le doute.
    private nonisolated static func only(
        _ matches: [Chat], from sender: String?, inGroup: Bool, names: (String) -> [String]
    ) -> Chat? {
        func words(_ name: String) -> Set<String> {
            Set(
                name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                    .split { !$0.isLetter && !$0.isNumber }.map(String.init))
        }
        let title = sender.map(WhatsApp.clean) ?? ""
        /// `nil` : Contacts ne connaît pas l'expéditeur, rien ne confirme ni ne dément.
        func isFromSender(_ chat: Chat) -> Bool? {
            guard !title.isEmpty, let handle = chat.sender else { return nil }
            if title == handle || title == chat.name { return true }
            let known = names(handle)
            // Un mot suffit : Messages peut n'afficher que le prénom.
            return known.isEmpty ? nil : known.contains { !words($0).isDisjoint(with: words(title)) }
        }
        // Un sous-titre annonce un groupe ; son absence ne prouve rien.
        let possible = matches.filter { (!inGroup || $0.isGroup) && isFromSender($0) != false }
        if Set(possible.map(\.guid)).count == 1 { return possible.first }
        let confirmed = possible.filter { isFromSender($0) == true }
        return Set(confirmed.map(\.guid)).count == 1 ? confirmed.first : nil
    }

    /// Dernier texte entre guillemets (« … » ou “…”).
    nonisolated static func quoted(_ text: String) -> String? {
        guard let open = text.lastIndex(where: { "«“".contains($0) }),
            let close = text.lastIndex(where: { "»”".contains($0) }), open < close
        else { return nil }
        let quote = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
        return quote.isEmpty ? nil : quote
    }

    /// Même citation, l'une des deux pouvant être coupée (« … »).
    private nonisolated static func sameQuote(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        func matches(_ cut: String, _ full: String) -> Bool {
            guard cut.hasSuffix("…") else { return false }
            let start = cut.dropLast().trimmingCharacters(in: .whitespaces)
            return start.count >= 12 && full.hasPrefix(start)
        }
        return matches(a, b) || matches(b, a)
    }

    private nonisolated static func normalize(_ text: String) -> String {
        WhatsApp.clean(text).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Messages reçus récemment, du plus récent au plus ancien.
    private nonisolated static func recentIncoming(at date: Date, within seconds: TimeInterval = 300) -> [Chat] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(chatDatabaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT c.guid, c.chat_identifier, c.display_name, c.style, h.id, m.text, m.associated_message_type,
                a.filename, a.mime_type, a.uti, m.is_audio_message,
                CASE WHEN m.text IS NULL THEN hex(substr(m.attributedBody, 1, 1500)) END
            FROM message m
            JOIN chat_message_join j ON j.message_id = m.ROWID
            JOIN chat c ON c.ROWID = j.chat_id
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            LEFT JOIN attachment a ON a.ROWID = (
                SELECT attachment_id FROM message_attachment_join WHERE message_id = m.ROWID LIMIT 1)
            WHERE m.is_from_me = 0 AND m.date BETWEEN ? AND ?
            ORDER BY m.date DESC LIMIT 30
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        // Dates de Messages : nanosecondes depuis 2001.
        let now = date.timeIntervalSinceReferenceDate
        sqlite3_bind_int64(statement, 1, Int64((now - seconds) * 1_000_000_000))
        sqlite3_bind_int64(statement, 2, Int64((now + 60) * 1_000_000_000))

        func string(_ column: Int32) -> String? {
            guard let text = sqlite3_column_text(statement, column) else { return nil }
            let value = String(cString: text)
            return value.isEmpty ? nil : value
        }
        var chats: [Chat] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let guid = string(0) else { continue }
            let identifier = string(1) ?? guid
            chats.append(
                Chat(
                    guid: guid, identifier: identifier, name: string(2),
                    // 43 : groupe, 45 : conversation à deux.
                    isGroup: sqlite3_column_int(statement, 3) == 43 || guid.contains(";+;"),
                    sender: string(4), text: string(5) ?? string(11).flatMap(MessagesInbox.attributedText(hex:)),
                    isReaction: (2000..<4000).contains(sqlite3_column_int(statement, 6)),
                    media: AlertMedia.make(
                        kind: AlertMedia.kind(
                            mime: string(8), uti: string(9), isAudioMessage: sqlite3_column_int(statement, 10) == 1),
                        path: string(7))
                ))
        }
        return chats
    }

    // MARK: - Notifications

    /// Notification de Messages, complétée par sa conversation.
    struct Message: Equatable {
        var title: String
        var body: String?
        /// Titre que montrerait la bannière (l'expéditeur dans un groupe) : pour les doublons.
        var bannerTitle: String?
        /// Qui écrit (aussi dans un groupe).
        var sender: String?
        var chat: Chat?

        var isGroup: Bool { chat?.isGroup ?? false }
        var canReply: Bool { chat != nil }
        /// Correspondant d'une conversation à deux (pour sa photo et pour l'ouvrir).
        var contact: String? { isGroup ? nil : chat?.sender ?? chat?.identifier }
    }

    /// Compose le message à partir de sa notification. Dans un groupe, macOS donne l'expéditeur
    /// en titre et « À Famille » (ou « À vous et Léa Martin ») en sous-titre.
    nonisolated static func message(title: String?, subtitle: String?, body: String?, chat: Chat?) -> Message? {
        func text(_ value: String?) -> String? { value.map(WhatsApp.clean).flatMap { $0.isEmpty ? nil : $0 } }
        let (titl, subt, body) = (text(title), text(subtitle), text(body))
        guard let chat, chat.isGroup else {
            guard let title = titl ?? body else { return nil }
            var shown = titl == nil ? nil : body
            // Réaction : « Léa Martin a adoré « … » » sous le titre « Léa Martin » répète son nom.
            if let titl, let text = body, text.hasPrefix(titl + " ") {
                let rest = text.dropFirst(titl.count + 1)
                shown = rest.prefix(1).uppercased() + rest.dropFirst()
            }
            return Message(title: title, body: shown, bannerTitle: titl, sender: titl, chat: chat)
        }
        // Groupe : son nom en titre, « Léa : message » en texte.
        let group = chat.name ?? subt.map(groupTitle)
        let sender = titl == chat.name ? nil : titl
        var shown = body
        if group != nil, let sender {
            if let text = body { shown = text.hasPrefix(sender) ? text : "\(sender) : \(text)" } else { shown = sender }
        }
        return Message(title: group ?? titl ?? String(localized: "Groupe"), body: shown, bannerTitle: titl, sender: sender, chat: chat)
    }

    /// « À vous et Léa Martin » → « Vous et Léa Martin ».
    private nonisolated static func groupTitle(_ subtitle: String) -> String {
        for prefix in ["À ", "A ", "To "] where subtitle.hasPrefix(prefix) {
            let rest = subtitle.dropFirst(prefix.count)
            return rest.prefix(1).uppercased() + rest.dropFirst()
        }
        return subtitle
    }

    // MARK: - Actions

    /// Adresse qui ouvre la conversation avec ce correspondant.
    nonisolated static func chatURL(contact: String) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+@.-_"))
        guard !contact.isEmpty, let encoded = contact.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "imessage://\(encoded)")
    }

    func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// Script qui envoie le texte dans la conversation.
    nonisolated static func sendScript(_ text: String, chatID: String) -> String {
        "tell application \"Messages\" to send \"\(AppleScriptRunner.escape(text))\" to chat id \"\(AppleScriptRunner.escape(chatID))\""
    }

    /// Script de secours pour une conversation à deux : envoi au correspondant par iMessage.
    nonisolated static func sendToParticipantScript(_ text: String, handle: String) -> String {
        """
        tell application "Messages"
            set theAccount to 1st account whose service type = iMessage
            send "\(AppleScriptRunner.escape(text))" to participant "\(AppleScriptRunner.escape(handle))" of theAccount
        end tell
        """
    }

    /// Envoie la réponse sans ouvrir Messages. `false` si Messages a refusé (autorisation
    /// d'automatisation refusée, conversation introuvable…).
    func reply(_ text: String, to chat: Chat) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if await AppleScriptRunner.runReportingError(Self.sendScript(text, chatID: chat.guid)).error == nil { return true }
        guard !chat.isGroup else { return false }
        let handle = chat.sender ?? chat.identifier
        return await AppleScriptRunner.runReportingError(Self.sendToParticipantScript(text, handle: handle)).error == nil
    }
}

/// Messages non lus de Messages, en haut de l'encoche ouverte : un clic ouvre Messages.
struct IMessageChip: View {
    @Environment(IMessage.self) private var messages
    let compact: Bool

    var body: some View {
        UnreadAppChip(
            bundleID: IMessage.bundleID, count: messages.unread, tint: .blue, symbol: "message.fill",
            help: messages.unread == 1
                ? String(localized: "1 message non lu dans Messages")
                : String(localized: "\(messages.unread) messages non lus dans Messages"),
            compact: compact
        ) { messages.open() }
    }
}
