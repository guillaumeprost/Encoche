import AppKit
import Observation
import SQLite3
import SwiftUI

/// Messages (iMessage, SMS) dans l'encoche : messages de groupe lisibles, réponse rapide
/// envoyée sans quitter l'app en cours, conversation ouverte d'un clic, messages non lus.
///
/// La notification (base de macOS) dit qu'un message est arrivé ; la base de Messages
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
    }

    nonisolated static let chatDatabaseURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Messages/chat.db")

    /// Conversation du message notifié : par l'identifiant de fil de la notification, sinon
    /// par le texte, parmi les messages reçus ces 5 dernières minutes. `nil` si rien ne
    /// correspond sûrement (on ne répond jamais à une conversation devinée).
    nonisolated static func findChat(thread: String?, text: String?) -> Chat? {
        pick(recentIncoming(), thread: thread, text: text)
    }

    /// Choisit la conversation parmi les messages reçus récents (du plus récent au plus ancien).
    nonisolated static func pick(_ candidates: [Chat], thread: String?, text: String?) -> Chat? {
        if let thread = thread.map(WhatsApp.clean), !thread.isEmpty,
            let chat = candidates.first(where: { $0.guid == thread || $0.identifier == thread || $0.guid.hasSuffix(";" + thread) })
        {
            return chat
        }
        guard let text = text.map(WhatsApp.clean), !text.isEmpty else { return nil }
        let normalized = normalize(text)
        if let chat = candidates.first(where: { $0.text.map(normalize) == normalized }) { return chat }
        // Notification tronquée (« … ») : le début du message suffit s'il est assez long.
        let start = normalized.hasSuffix("…") ? String(normalized.dropLast()) : normalized
        guard start.count >= 12 else { return nil }
        return candidates.first(where: { $0.text.map(normalize)?.hasPrefix(start) == true })
    }

    private nonisolated static func normalize(_ text: String) -> String {
        WhatsApp.clean(text).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Messages reçus ces 5 dernières minutes, du plus récent au plus ancien.
    private nonisolated static func recentIncoming() -> [Chat] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(chatDatabaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT c.guid, c.chat_identifier, c.display_name, c.style, h.id, m.text
            FROM message m
            JOIN chat_message_join j ON j.message_id = m.ROWID
            JOIN chat c ON c.ROWID = j.chat_id
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE m.is_from_me = 0 AND m.date > ?
            ORDER BY m.date DESC LIMIT 30
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        // Dates de Messages : nanosecondes depuis 2001.
        let since = (Date().timeIntervalSinceReferenceDate - 300) * 1_000_000_000
        sqlite3_bind_int64(statement, 1, Int64(since))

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
                    sender: string(4), text: string(5)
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

    /// Lit la requête d'une notification de Messages (dictionnaire `req` de la base).
    nonisolated static func message(from request: [String: Any], chat: Chat?) -> Message? {
        func text(_ key: String) -> String? {
            (request[key] as? String).map(WhatsApp.clean).flatMap { $0.isEmpty ? nil : $0 }
        }
        let titl = text("titl")
        let subt = text("subt")
        let body = text("body")
        guard let chat, chat.isGroup else {
            guard let title = titl ?? body else { return nil }
            return Message(title: title, body: titl == nil ? nil : body, bannerTitle: titl, sender: titl, chat: chat)
        }
        // Groupe : son nom en titre, « Léa : message » en texte.
        let group = chat.name ?? subt ?? titl ?? "Groupe"
        let sender = [titl, subt].compactMap { $0 }.first { $0 != group }
        var shown = body
        if let sender, let text = body, !text.hasPrefix(sender) { shown = "\(sender) : \(text)" }
        if body == nil { shown = sender }
        return Message(title: group, body: shown, bannerTitle: titl, sender: sender, chat: chat)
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
            help: messages.unread == 1 ? "1 message non lu dans Messages" : "\(messages.unread) messages non lus dans Messages",
            compact: compact
        ) { messages.open() }
    }
}
