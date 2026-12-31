import Foundation

/// Une conversation d'une messagerie, réduite à son dernier message.
struct Conversation: Identifiable, Equatable, Sendable {
    /// Ce qu'on peut y faire sans quitter l'encoche.
    enum Reply: Equatable, Sendable {
        case iMessage(IMessage.Chat)
        case whatsApp(phone: String)
    }

    var id: String
    var bundleID: String
    var title: String
    /// Dernier message, précédé de son auteur dans un groupe (ou « Vous »).
    var preview: String
    var date: Date
    /// Ancienneté écrite par le site, quand `date` n'est qu'une estimation.
    var dateLabel: String?
    var unread = 0
    var avatar: AlertAvatar
    /// Réseau d'une conversation lue par l'app maison, qui en réunit deux.
    var service: SharedInbox.Service?
    /// Photo ou vidéo du dernier message.
    var media: AlertMedia?
    var url: URL?
    var reply: Reply?

    /// « Vous : … », « Léa : … » dans un groupe, le texte seul sinon.
    static func preview(_ text: String, fromMe: Bool, sender: String?) -> String {
        if fromMe { return String(localized: "Vous : \(text)") }
        guard let sender, !sender.isEmpty else { return text }
        return "\(sender) : \(text)"
    }

    /// Auteur et texte du dernier message, pour les distinguer.
    var previewParts: (author: String?, text: String) {
        Self.parts(of: preview, isGroup: avatar.isGroup, fromWebsite: service != nil)
    }

    /// « Léa : Coucou » → (« Léa », « Coucou »). Dans une conversation à deux, seul « Vous » est un
    /// auteur ; le reste appartient au message.
    static func parts(of preview: String, isGroup: Bool, fromWebsite: Bool = false) -> (author: String?, text: String) {
        guard let colon = preview.firstIndex(of: ":") else { return (nil, preview) }
        let after = preview.index(after: colon)
        let author = preview[..<colon].trimmingCharacters(in: .whitespaces)
        let text = preview[after...].trimmingCharacters(in: .whitespaces)
        // L'app maison ne reconnaît pas tous les groupes : « Lucas: … » (un prénom collé aux
        // deux-points, comme l'écrit Messenger) y désigne aussi l'auteur.
        let isAttachedFirstName =
            fromWebsite && author.first?.isUppercase == true && author.allSatisfy { $0.isLetter || $0 == "-" }
            && preview[..<colon].last?.isWhitespace == false
        // « 12:30 » et « https://… » ne sont pas des auteurs.
        guard after < preview.endIndex, preview[after].isWhitespace, !text.isEmpty, !author.isEmpty, author.count <= 30,
            isGroup || author == String(localized: "Vous") || isAttachedFirstName
        else { return (nil, preview) }
        return (author, text)
    }

    /// Messagerie d'où vient la conversation, pour le filtre de l'onglet.
    var source: String { service?.rawValue ?? bundleID }

    /// Texte sur une ligne, sans les marques des pièces jointes ; `nil` s'il ne reste rien.
    static func oneLine(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = WhatsApp.clean(text.replacingOccurrences(of: "\u{FFFC}", with: ""))
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    static func mediaLabel(_ kind: AlertMedia.Kind) -> String {
        switch kind {
        case .photo: String(localized: "Photo")
        case .video: String(localized: "Vidéo")
        case .voice: String(localized: "Message vocal")
        }
    }

    /// « 14:05 », « Hier », « lun. », « 3 déc. ».
    static func shortDate(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return date.formatted(date: .omitted, time: .shortened)
        case 1: return String(localized: "Hier")
        case 2..<7: return date.formatted(.dateTime.weekday(.abbreviated))
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    // MARK: - Messenger

    /// Sans la liste de l'app maison (`SharedInbox`), les conversations de Messenger viennent des
    /// notifications reçues. Elles sont lues dès qu'on a ouvert l'app.
    static func messenger(history: [NotchAlert], lastActivated: [String: Date], now: Date) -> [Conversation] {
        var result: [Conversation] = []
        for alert in history.sorted(by: { $0.date > $1.date }) {
            guard case .app(let bundleID) = alert.icon, SmartStack.messengerApps.contains(bundleID) else { continue }
            let isUnread =
                now.timeIntervalSince(alert.date) < SmartStack.messageWindow
                && (lastActivated[bundleID] ?? .distantPast) < alert.date
            let id = "messenger:\(alert.title)"
            if let index = result.firstIndex(where: { $0.id == id }) {
                if isUnread { result[index].unread += 1 }
                continue
            }
            result.append(
                Conversation(
                    id: id, bundleID: bundleID, title: alert.title, preview: oneLine(alert.body) ?? String(localized: "Message"),
                    date: alert.date, unread: isUnread ? 1 : 0, avatar: alert.avatar ?? AlertAvatar(name: alert.title)))
        }
        return result
    }
}
