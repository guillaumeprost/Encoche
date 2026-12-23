import AppKit
import Observation

/// Dernières conversations de Messages et de WhatsApp, lues dans leurs bases (jamais modifiées).
@Observable
@MainActor
final class MessagesInbox {
    private(set) var conversations: [Conversation] = []
    /// Messenger et Instagram, lus dans le fichier de l'app maison.
    private(set) var shared: [Conversation] = []
    /// La liste de Messenger est lue : ses notifications ne servent plus à la reconstituer.
    private(set) var readsMessenger = false
    /// Une première lecture a eu lieu.
    private(set) var isLoaded = false

    nonisolated static let limit = 25
    /// Dates des bases à la dernière lecture : rien n'est relu tant qu'elles n'ont pas changé.
    @ObservationIgnored private var stamp: [Date?] = []
    @ObservationIgnored private var sharedStamp: (date: Date?, isRunning: Bool)?
    /// Noms déjà cherchés dans Contacts, par numéro ou e-mail.
    @ObservationIgnored private var names: [String: String] = [:]

    func refresh() async {
        let stamp = Self.modificationDates()
        guard stamp != self.stamp else { return }
        self.stamp = stamp
        let known = names
        let (messages, names, whatsApp) = await Task.detached(priority: .userInitiated) {
            let (messages, names) = Self.iMessageConversations(names: known)
            return (messages, names, Self.whatsAppConversations())
        }.value
        self.names = names
        conversations = (messages + whatsApp).sorted { $0.date > $1.date }
        isLoaded = true
    }

    /// Petit fichier, relu seulement s'il a changé ou si l'app maison vient d'être ouverte ou quittée.
    func refreshShared() {
        let date = try? FileManager.default.attributesOfItem(atPath: SharedInbox.file.path)[.modificationDate] as? Date
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: SharedInbox.bundleID).isEmpty
        if let sharedStamp, sharedStamp == (date, isRunning) { return }
        sharedStamp = (date, isRunning)
        let services = SharedInbox.read()
        readsMessenger = services[.messenger] != nil
        shared = SharedInbox.conversations(services, isRunning: isRunning)
    }

    /// Messenger et Instagram ; à défaut, ce que disent les notifications de Messenger.
    func social(history: [NotchAlert], lastActivated: [String: Date], now: Date) -> [Conversation] {
        readsMessenger ? shared : shared + Conversation.messenger(history: history, lastActivated: lastActivated, now: now)
    }

    /// Les nouveaux messages arrivent d'abord dans le journal (`-wal`) de la base.
    private nonisolated static func modificationDates() -> [Date?] {
        [IMessage.chatDatabaseURL, WhatsApp.chatDatabaseURL].flatMap { [$0.path, $0.path + "-wal"] }
            .map { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
    }

    // MARK: - WhatsApp

    private nonisolated static func whatsAppConversations() -> [Conversation] {
        // Types 6 et 10 : événements du groupe ou de la conversation, pas des messages.
        SQLiteReader.rows(
            in: WhatsApp.chatDatabaseURL,
            """
            SELECT s.ZCONTACTJID, s.ZPARTNERNAME, s.ZCONTACTIDENTIFIER, s.ZUNREADCOUNT, m.ZMESSAGEDATE, m.ZISFROMME,
                m.ZTEXT, m.ZMESSAGETYPE, COALESCE(g.ZCONTACTNAME, g.ZFIRSTNAME),
                COALESCE(mi.ZMEDIALOCALPATH, mi.ZXMPPTHUMBPATH), mi.ZMOVIEDURATION
            FROM ZWACHATSESSION s
            JOIN ZWAMESSAGE m ON m.Z_PK = (
                SELECT Z_PK FROM ZWAMESSAGE WHERE ZCHATSESSION = s.Z_PK AND ZMESSAGETYPE NOT IN (6, 10)
                ORDER BY ZMESSAGEDATE DESC LIMIT 1)
            LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
            LEFT JOIN ZWAMEDIAITEM mi ON mi.ZMESSAGE = m.Z_PK
            WHERE s.ZREMOVED = 0 AND s.ZHIDDEN = 0 AND s.ZARCHIVED = 0 AND s.ZSESSIONTYPE IN (0, 1)
            ORDER BY m.ZMESSAGEDATE DESC LIMIT \(limit)
            """
        ).compactMap(whatsAppConversation)
    }

    nonisolated static func whatsAppConversation(_ row: [String?]) -> Conversation? {
        guard row.count == 11, let jid = row[0], let title = Conversation.oneLine(row[1]),
            let date = row[4].flatMap(Double.init)
        else { return nil }
        let isGroup = jid.hasSuffix("@g.us")
        let phone = isGroup ? nil : WhatsApp.phone(inJID: row[2]) ?? WhatsApp.phone(inJID: jid)
        let text = Conversation.oneLine(row[6]) ?? whatsAppLabel(type: row[7])
        // Une miniature n'est pas une vidéo à lire, seulement son image.
        let isThumbnail = row[9]?.hasSuffix(".thumb") == true
        var media = WhatsApp.media(type: isThumbnail && row[7] == "2" ? "1" : row[7], path: row[9], duration: row[10])
        if media?.kind == .voice { media = nil }
        return Conversation(
            id: "whatsapp:\(jid)", bundleID: WhatsApp.bundleID, title: title,
            preview: Conversation.preview(text, fromMe: row[5] == "1", sender: isGroup ? Conversation.oneLine(row[8]) : nil),
            date: Date(timeIntervalSinceReferenceDate: date),
            // -1 : marquée non lue à la main.
            unread: abs(row[3].flatMap(Int.init) ?? 0),
            avatar: AlertAvatar(name: title, isGroup: isGroup, handle: phone, whatsAppID: jid),
            media: media, url: phone.flatMap { WhatsApp.chatURL(phone: $0) }, reply: phone.map { .whatsApp(phone: $0) })
    }

    private nonisolated static func whatsAppLabel(type: String?) -> String {
        switch type {
        case "1": Conversation.mediaLabel(.photo)
        case "2": Conversation.mediaLabel(.video)
        case "3": Conversation.mediaLabel(.voice)
        case "4": String(localized: "Contact")
        case "5": String(localized: "Position")
        case "8": String(localized: "Document")
        case "11": "GIF"
        case "14": String(localized: "Message supprimé")
        case "15": String(localized: "Autocollant")
        default: String(localized: "Message")
        }
    }

    // MARK: - Messages

    private nonisolated static func iMessageConversations(names: [String: String]) -> ([Conversation], [String: String]) {
        let month = (Date().timeIntervalSinceReferenceDate - 30 * 86_400) * 1_000_000_000
        // Les expéditeurs inconnus ne sont gardés que s'ils ont un vrai numéro ou un e-mail : ni codes
        // reçus par SMS, ni publicités. 1000…3999 : réactions et autocollants posés sur un message.
        let rows = SQLiteReader.rows(
            in: IMessage.chatDatabaseURL,
            """
            WITH recent AS (
                SELECT chat_id, MAX(message_date) AS date FROM chat_message_join GROUP BY chat_id ORDER BY date DESC LIMIT 80)
            SELECT c.guid, c.chat_identifier, c.display_name, c.style, m.date, m.is_from_me, m.text,
                CASE WHEN m.text IS NULL THEN hex(substr(m.attributedBody, 1, 1500)) END, h.id,
                a.filename, a.mime_type, a.uti, m.is_audio_message,
                (SELECT COUNT(*) FROM chat_message_join j JOIN message u ON u.ROWID = j.message_id
                    WHERE j.chat_id = c.ROWID AND j.message_date > ? AND u.is_read = 0 AND u.is_from_me = 0 AND u.item_type = 0
                        AND COALESCE(u.associated_message_type, 0) NOT BETWEEN 1000 AND 3999),
                (SELECT group_concat(p.id, ',') FROM chat_handle_join ch JOIN handle p ON p.ROWID = ch.handle_id
                    WHERE ch.chat_id = c.ROWID)
            FROM recent r
            JOIN chat c ON c.ROWID = r.chat_id
            JOIN message m ON m.ROWID = (
                SELECT l.ROWID FROM chat_message_join j JOIN message l ON l.ROWID = j.message_id
                WHERE j.chat_id = c.ROWID AND l.item_type = 0
                    AND COALESCE(l.associated_message_type, 0) NOT BETWEEN 1000 AND 3999
                ORDER BY j.message_date DESC LIMIT 1)
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            LEFT JOIN attachment a ON a.ROWID = (
                SELECT attachment_id FROM message_attachment_join WHERE message_id = m.ROWID LIMIT 1)
            WHERE c.is_archived = 0
                AND (c.is_filtered = 0
                    OR (c.is_filtered = 1 AND (c.chat_identifier LIKE '+%' OR c.chat_identifier LIKE '%@%')))
            ORDER BY m.date DESC LIMIT \(limit)
            """, [month])
        var names = names
        func name(_ handle: String) -> String {
            if let name = names[handle] { return name }
            // Sans fiche, rien n'est retenu : elle peut être ajoutée plus tard.
            guard let name = ContactPhotos.names(for: handle).first else { return handle }
            names[handle] = name
            return name
        }
        let conversations = rows.compactMap { iMessageConversation($0, name: name) }
        return (conversations, names)
    }

    nonisolated static func iMessageConversation(_ row: [String?], name: (String) -> String) -> Conversation? {
        guard row.count == 15, let guid = row[0], let identifier = row[1], let date = row[4].flatMap(Double.init) else { return nil }
        let isGroup = row[3] == "43"
        let sender = row[8]
        let title =
            if isGroup {
                Conversation.oneLine(row[2])
                    ?? (row[14] ?? "").split(separator: ",").map { firstName(name(String($0))) }.joined(separator: ", ")
            } else {
                name(identifier)
            }
        let kind = AlertMedia.kind(mime: row[10], uti: row[11], isAudioMessage: row[12] == "1")
        let text =
            Conversation.oneLine(row[6] ?? row[7].flatMap(attributedText(hex:)))
            ?? kind.map(Conversation.mediaLabel)
            ?? (row[9] == nil ? String(localized: "Message") : String(localized: "Pièce jointe"))
        let chat = IMessage.Chat(
            guid: guid, identifier: identifier, name: row[2], isGroup: isGroup, sender: isGroup ? sender : identifier)
        return Conversation(
            id: "imessage:\(guid)", bundleID: IMessage.bundleID, title: title.isEmpty ? String(localized: "Groupe") : title,
            preview: Conversation.preview(text, fromMe: row[5] == "1", sender: isGroup ? sender.map { firstName(name($0)) } : nil),
            date: Date(timeIntervalSinceReferenceDate: date / 1_000_000_000),
            unread: row[13].flatMap(Int.init) ?? 0,
            avatar: AlertAvatar(name: title, isGroup: isGroup, handle: isGroup ? nil : identifier, messagesChatID: guid),
            media: kind == .voice ? nil : AlertMedia.make(kind: kind, path: row[9]),
            url: isGroup ? nil : IMessage.chatURL(contact: identifier), reply: .iMessage(chat))
    }

    /// « Léa Martin » → « Léa » ; un numéro reste entier.
    private nonisolated static func firstName(_ name: String) -> String {
        guard name.first?.isLetter == true else { return name }
        return name.split(separator: " ").first.map(String.init) ?? name
    }

    /// Texte d'un `attributedBody` (archive « typedstream ») : macOS laisse souvent la colonne `text` vide.
    /// Après la classe `NSString` viennent `84 01 2B`, la longueur, puis le texte en UTF-8.
    nonisolated static func attributedText(hex: String) -> String? {
        let digits = Array(hex.utf8)
        let bytes = stride(from: 0, to: digits.count - 1, by: 2).compactMap {
            UInt8(String(decoding: digits[$0..<$0 + 2], as: UTF8.self), radix: 16)
        }
        guard let name = bytes.firstRange(of: Array("NSString".utf8)),
            let mark = bytes[name.upperBound...].firstRange(of: [0x84, 0x01, 0x2B])
        else { return nil }
        var rest = bytes[mark.upperBound...]
        guard let first = rest.popFirst() else { return nil }
        var length = Int(first)
        // 0x81 : longueur sur 2 octets ; 0x82 : sur 4 (petit-boutiste).
        if let size = [0x81: 2, 0x82: 4][length] {
            guard rest.count >= size else { return nil }
            length = rest.prefix(size).reversed().reduce(0) { $0 << 8 | Int($1) }
            rest = rest.dropFirst(size)
        }
        return String(decoding: rest.prefix(length), as: UTF8.self)
    }
}
