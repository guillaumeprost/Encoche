import AppKit
import CoreAudio
import Observation
import SwiftUI

/// WhatsApp dans l'encoche : messages de groupe lisibles, réponse rapide, conversation
/// ouverte d'un clic, appels et messages non lus.
///
/// WhatsApp n'a pas d'API sur Mac. Ce qu'on en sait vient de la base des notifications de
/// macOS (numéro de l'expéditeur, conversation, groupe, pastille de l'app), de son adresse
/// `whatsapp://send?phone=…` (conversation avec un numéro, texte prérempli) et de
/// l'Accessibilité (envoyer le texte, boutons de l'appel).
@Observable
@MainActor
final class WhatsApp {
    nonisolated static let bundleID = "net.whatsapp.WhatsApp"

    /// Messages non lus : la pastille de l'app, que macOS enregistre (0 si inconnue).
    var unread = 0

    var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) != nil }

    // MARK: - Notifications

    /// Notification de WhatsApp lue dans la base de macOS.
    struct Message: Equatable {
        /// Qui écrit (titre de la notification).
        var sender: String?
        /// Nom du groupe (sous-titre de la notification), `nil` pour une conversation à deux.
        var group: String?
        var text: String?
        /// Identifiant de la conversation (`…@g.us` pour un groupe, `…@lid` ou `…@s.whatsapp.net` sinon).
        var chatID: String?
        /// Numéro de l'expéditeur (« +33… »), quand WhatsApp le donne.
        var phone: String?
        /// Photo, vidéo ou vocal joint, trouvé dans la base de WhatsApp.
        var media: AlertMedia?
        /// Catégorie : `message`, `incoming-reaction`, `incoming-voice-call`, `missed-call`…
        var category: String?

        var isGroup: Bool {
            if let chatID { return chatID.hasSuffix("@g.us") }
            return group != nil
        }

        /// Appel qui sonne : il est montré par le suivi des appels, pas comme un message.
        var isIncomingCall: Bool { WhatsApp.isIncomingCall(category: category) }

        /// Titre affiché : le groupe, sinon l'expéditeur.
        var title: String? { isGroup ? (group ?? sender) : sender }

        /// Texte affiché : « Léa : message » dans un groupe.
        var body: String? {
            guard isGroup, let sender, group != nil else { return text }
            guard let text, !text.isEmpty else { return sender }
            return "\(sender) : \(text)"
        }

        /// On peut ouvrir la conversation et y répondre (pas les groupes : WhatsApp n'a pas
        /// d'adresse pour les ouvrir).
        var canReply: Bool {
            guard !isGroup, phone != nil else { return false }
            return category == nil || ["message", "missed-call", "missed-video-call", "message-otp"].contains(category!)
        }
    }

    nonisolated static func isIncomingCall(category: String?) -> Bool {
        guard let category else { return false }
        return category.hasPrefix("incoming-") && category.hasSuffix("-call")
    }

    /// Lit la requête d'une notification de WhatsApp (dictionnaire `req` de la base).
    nonisolated static func message(from request: [String: Any]) -> Message {
        func text(_ key: String) -> String? {
            (request[key] as? String).map(clean).flatMap { $0.isEmpty ? nil : $0 }
        }
        return Message(
            sender: text("titl"),
            group: text("subt"),
            text: text("body"),
            chatID: text("thre"),
            phone: (request["uncc"] as? Data).flatMap(senderPhone(inArchive:)),
            category: request["cate"] as? String
        )
    }

    /// Numéro de l'expéditeur dans le contexte de communication archivé (`uncc`) : le seul
    /// texte de la forme « +33612345678 ».
    nonisolated static func senderPhone(inArchive data: Data) -> String? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let objects = plist["$objects"] as? [Any]
        else { return nil }
        return objects.lazy.compactMap { $0 as? String }.first(where: isPhoneNumber)
    }

    nonisolated static func isPhoneNumber(_ text: String) -> Bool {
        guard text.hasPrefix("+") else { return false }
        let digits = text.dropFirst().filter { !" -.()".contains($0) }
        return (6...15).contains(digits.count) && digits.allSatisfy(\.isASCII) && digits.allSatisfy(\.isNumber)
    }

    /// Retire les marques de sens d'écriture (U+200E…) que WhatsApp met devant ses textes.
    nonisolated static func clean(_ text: String) -> String {
        let marks: Set<Unicode.Scalar> = [
            "\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}",
        ]
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !marks.contains($0) })
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Base de WhatsApp

    nonisolated static let chatDatabaseURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite")

    /// Conversation enregistrée par WhatsApp, et son dernier message reçu à l'instant.
    struct Session: Equatable {
        var name: String
        var chatID: String
        var phone: String?
        /// Dernier message reçu dans la minute et demie (`nil` : aucun, ou sans texte).
        var recentText: String?
        var recentSender: String?
        var recentMedia: AlertMedia?
        var hasRecent = false
    }

    /// Message affiché par une bannière. macOS n'en donne que le titre et le texte (parfois
    /// seulement un résumé) : la base de WhatsApp fournit la conversation, donc la photo et
    /// le numéro, et le vrai texte à la place du résumé.
    nonisolated static func message(
        title: String, subtitle: String?, body: String?, isSummary: Bool, at date: Date = Date()
    ) -> Message {
        let names = [subtitle, title].compactMap { $0 }.map(clean).filter { !$0.isEmpty }
        return message(
            title: title, subtitle: subtitle, body: body, isSummary: isSummary,
            session: pick(sessions(named: names.first ?? "", at: date)))
    }

    nonisolated static func message(
        title: String, subtitle: String?, body: String?, isSummary: Bool, session: Session?
    ) -> Message {
        let title = clean(title)
        let subtitle = subtitle.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        let body = body.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        let isGroup = session?.chatID.hasSuffix("@g.us") ?? (subtitle != nil)
        let group = isGroup ? (session?.name ?? subtitle) : nil
        // Titre de la bannière : l'expéditeur, ou le groupe quand macOS en résume les messages.
        let sender = isGroup && title == group ? (isSummary ? session?.recentSender : nil) : title
        return Message(
            sender: sender, group: group, text: isSummary ? (session?.recentText ?? body) : body,
            chatID: session?.chatID, phone: isGroup ? nil : session?.phone, media: session?.recentMedia)
    }

    /// La conversation, si elle est sûre : seule à ce nom, ou seule à avoir reçu un message à l'instant.
    nonisolated static func pick(_ sessions: [Session]) -> Session? {
        if sessions.count == 1 { return sessions[0] }
        let recent = sessions.filter(\.hasRecent)
        return recent.count == 1 ? recent[0] : nil
    }

    private nonisolated static func sessions(named name: String, at date: Date) -> [Session] {
        guard !name.isEmpty else { return [] }
        let rows = SQLiteReader.rows(
            in: chatDatabaseURL,
            """
            SELECT Z_PK, ZPARTNERNAME, ZCONTACTJID, ZCONTACTIDENTIFIER FROM ZWACHATSESSION
            WHERE ZPARTNERNAME IS NOT NULL AND ZCONTACTJID IS NOT NULL ORDER BY ZLASTMESSAGEDATE DESC
            """)
        let now = date.timeIntervalSinceReferenceDate
        return rows.compactMap { row in
            guard let key = row[0].flatMap(Double.init), let partner = row[1], let chatID = row[2], clean(partner) == name,
                ["@lid", "@g.us", "@s.whatsapp.net"].contains(where: chatID.hasSuffix)
            else { return nil }
            var session = Session(name: name, chatID: chatID, phone: phone(inJID: row[3]) ?? phone(inJID: chatID))
            let recent = SQLiteReader.rows(
                in: chatDatabaseURL,
                """
                SELECT m.ZTEXT, COALESCE(g.ZCONTACTNAME, g.ZFIRSTNAME), m.ZMESSAGETYPE, mi.ZMEDIALOCALPATH,
                    mi.ZMOVIEDURATION
                FROM ZWAMESSAGE m
                LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
                LEFT JOIN ZWAMEDIAITEM mi ON mi.ZMESSAGE = m.Z_PK
                WHERE m.ZCHATSESSION = ? AND m.ZISFROMME = 0 AND m.ZMESSAGEDATE BETWEEN ? AND ?
                ORDER BY m.ZMESSAGEDATE DESC LIMIT 1
                """, [key, now - 90, now + 5])
            if let last = recent.first {
                session.hasRecent = true
                session.recentText = last[0].map(clean).flatMap { $0.isEmpty ? nil : $0 }
                session.recentSender = last[1].map(clean).flatMap { $0.isEmpty ? nil : $0 }
                session.recentMedia = media(type: last[2], path: last[3], duration: last[4])
            }
            return session
        }
    }

    /// Photo, vidéo ou vocal du dernier message reçu dans cette conversation (moins d'1 min 30).
    nonisolated static func recentMedia(chatID: String, at date: Date = Date()) -> AlertMedia? {
        let now = date.timeIntervalSinceReferenceDate
        let rows = SQLiteReader.rows(
            in: chatDatabaseURL,
            """
            SELECT m.ZMESSAGETYPE, mi.ZMEDIALOCALPATH, mi.ZMOVIEDURATION FROM ZWAMESSAGE m
            JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
            LEFT JOIN ZWAMEDIAITEM mi ON mi.ZMESSAGE = m.Z_PK
            WHERE s.ZCONTACTJID = ? AND m.ZISFROMME = 0 AND m.ZMESSAGEDATE BETWEEN ? AND ?
            ORDER BY m.ZMESSAGEDATE DESC LIMIT 1
            """, [chatID, now - 90, now + 5])
        guard let row = rows.first else { return nil }
        return media(type: row[0], path: row[1], duration: row[2])
    }

    /// Média d'un message : types 1 (photo), 2 (vidéo) et 3 (vocal) de WhatsApp.
    nonisolated static func media(type: String?, path: String?, duration: String?) -> AlertMedia? {
        let kinds: [String: AlertMedia.Kind] = ["1": .photo, "2": .video, "3": .voice]
        guard let path else { return nil }
        let file = chatDatabaseURL.deletingLastPathComponent().appendingPathComponent("Message").appendingPathComponent(path)
        return AlertMedia.make(kind: type.flatMap { kinds[$0] }, path: file.path, duration: duration.flatMap(Double.init))
    }

    /// Autres identifiants de la même personne : WhatsApp la désigne par son numéro
    /// (`…@s.whatsapp.net`) ou par un identifiant interne (`…@lid`), selon l'endroit.
    nonisolated static func aliases(of id: String) -> [String] {
        guard id.hasSuffix("@lid") || id.hasSuffix("@s.whatsapp.net") else { return [] }
        let chats = SQLiteReader.rows(
            in: chatDatabaseURL,
            "SELECT ZCONTACTJID, ZCONTACTIDENTIFIER FROM ZWACHATSESSION WHERE ZCONTACTJID = ? OR ZCONTACTIDENTIFIER = ?",
            [id, id])
        let contacts = SQLiteReader.rows(
            in: chatDatabaseURL.deletingLastPathComponent().appendingPathComponent("ContactsV2.sqlite"),
            "SELECT ZLID, ZWHATSAPPID FROM ZWAADDRESSBOOKCONTACT WHERE ZLID = ? OR ZWHATSAPPID = ?", [id, id])
        return otherIDs(of: id, in: chats + contacts)
    }

    nonisolated static func otherIDs(of id: String, in rows: [[String?]]) -> [String] {
        var result: [String] = []
        for other in rows.joined().compactMap({ $0 }) where other != id && !result.contains(other) { result.append(other) }
        return result
    }

    /// « 33612345678@s.whatsapp.net » → « +33612345678 » (les `…@lid` ne contiennent pas de numéro).
    nonisolated static func phone(inJID jid: String?) -> String? {
        guard let jid, jid.hasSuffix("@s.whatsapp.net") else { return nil }
        let phone = "+" + jid.prefix { $0 != "@" }
        return isPhoneNumber(phone) ? phone : nil
    }

    // MARK: - Conversation

    /// Adresse qui ouvre la conversation avec ce numéro, texte prérempli si donné.
    nonisolated static func chatURL(phone: String, text: String? = nil) -> URL? {
        let digits = phone.filter { $0.isASCII && $0.isNumber }
        guard digits.count >= 6 else { return nil }
        var query = "phone=\(digits)"
        if let text, !text.isEmpty {
            // Encodage strict : « + » et « & » doivent arriver tels quels dans le message.
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            guard let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            query += "&text=\(encoded)"
        }
        return URL(string: "whatsapp://send?\(query)")
    }

    func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    enum ReplyResult {
        /// Envoyé, et l'app d'avant est revenue devant.
        case sent
        /// Texte prérempli dans WhatsApp, à envoyer à la main (champ illisible).
        case drafted
        case failed
    }

    /// Répond depuis l'encoche : ouvre la conversation avec le texte prérempli, l'envoie
    /// (Entrée) une fois sûr que le champ contient exactement ce texte, puis rend la main à
    /// l'app d'avant. Si le champ ne peut pas être vérifié, rien n'est envoyé à l'aveugle :
    /// le texte reste prêt dans WhatsApp.
    func reply(_ text: String, phone: String) async -> ReplyResult {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let url = Self.chatURL(phone: phone, text: text) else { return .failed }
        let previous = NSWorkspace.shared.frontmostApplication
        guard NSWorkspace.shared.open(url) else { return .failed }

        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == Self.bundleID,
                AXIsProcessTrusted()
            else { continue }
            guard Self.composerHolds(text, pid: app.processIdentifier) else { continue }
            AX.press(key: 36, to: app.processIdentifier) // Entrée
            try? await Task.sleep(for: .milliseconds(350))
            if let previous, previous.bundleIdentifier != Self.bundleID,
                previous.processIdentifier != ProcessInfo.processInfo.processIdentifier
            {
                previous.activate()
            }
            return .sent
        }
        return .drafted
    }

    /// Le champ de saisie de WhatsApp (élément qui a le focus) contient exactement ce texte.
    nonisolated static func composerHolds(_ text: String, pid: pid_t) -> Bool {
        let app = AX.app(pid, manual: true)
        guard let focused = AX.element(app, kAXFocusedUIElementAttribute),
            let value = AX.string(focused, kAXValueAttribute)
        else { return false }
        return sameText(value, text)
    }

    nonisolated static func sameText(_ a: String, _ b: String) -> Bool {
        func normalize(_ text: String) -> String {
            clean(text).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        return normalize(a) == normalize(b)
    }

    // MARK: - Appels

    /// WhatsApp utilise le micro (un appel est en cours dans l'app).
    nonisolated static func isUsingMicrophone() -> Bool {
        guard let processes = AudioHardware.objects(kAudioHardwarePropertyProcessObjectList) else { return false }
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        return processes.contains { process in
            guard AudioHardware.flag(kAudioProcessPropertyIsRunningInput, on: process) == true else { return false }
            if let id = AudioHardware.string(kAudioProcessPropertyBundleID, on: process),
                id.lowercased().hasPrefix(bundleID.lowercased())
            {
                return true
            }
            let pid: pid_t? = AudioHardware.get(kAudioProcessPropertyPID, on: process)
            return pid.map(pids.contains) ?? false
        }
    }

    /// Libellés des boutons de l'appel dans WhatsApp (français, anglais).
    nonisolated static let leaveLabels = [
        "Raccrocher", "Terminer l'appel", "Fin de l'appel", "Quitter l'appel", "End call", "Hang up", "Leave call",
    ]
    nonisolated static let cameraLabels = [
        "Caméra", "Activer la caméra", "Désactiver la caméra", "Activer la vidéo", "Désactiver la vidéo",
        "Camera", "Turn on camera", "Turn off camera", "Turn on video", "Turn off video",
    ]

    /// Le libellé d'un bouton correspond (marques d'écriture et apostrophes courbes ignorées).
    nonisolated static func matches(_ label: String, labels: [String]) -> Bool {
        let normalized = clean(label).replacingOccurrences(of: "’", with: "'")
        guard !normalized.isEmpty else { return false }
        return labels.contains { normalized.localizedCaseInsensitiveCompare($0) == .orderedSame || normalized.hasPrefix($0 + " ") }
    }

    /// Clique sur un bouton de la fenêtre d'appel de WhatsApp (Accessibilité).
    @discardableResult
    nonisolated static func pressCallButton(labels: [String]) -> Bool {
        guard AXIsProcessTrusted(),
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        else { return false }
        let app = AX.app(pid, manual: true)
        for window in AX.elements(app, kAXWindowsAttribute) {
            if let button = AX.first(
                in: window, maxDepth: 25,
                where: { AX.role($0) == "AXButton" && matches(AX.label(of: $0), labels: labels) })
            {
                return AX.press(button)
            }
        }
        return false
    }
}

/// Messages WhatsApp non lus, en haut de l'encoche ouverte : un clic ouvre WhatsApp.
struct WhatsAppChip: View {
    @Environment(WhatsApp.self) private var whatsApp
    let compact: Bool

    var body: some View {
        UnreadAppChip(
            bundleID: WhatsApp.bundleID, count: whatsApp.unread, tint: .green, symbol: "message.fill",
            help: whatsApp.unread == 1
                ? String(localized: "1 message WhatsApp non lu")
                : String(localized: "\(whatsApp.unread) messages WhatsApp non lus"),
            compact: compact
        ) { whatsApp.open() }
    }
}

/// Pastille d'une messagerie : icône de l'app et nombre de non lus. Elle fait un petit saut
/// à chaque nouveau message.
struct UnreadAppChip: View {
    let bundleID: String
    let count: Int
    let tint: Color
    let symbol: String
    let help: String
    let compact: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 4) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            .foregroundStyle(tint)
            .padding(.horizontal, compact ? 6 : 8)
            .frame(height: 22)
            .background(Capsule().fill(tint.opacity(0.16)))
            .contentShape(Capsule())
            .keyframeAnimator(initialValue: CGFloat(0), trigger: count) { view, lift in
                view.offset(y: -lift).scaleEffect(1 + lift / 30)
            } keyframes: { _ in
                SpringKeyframe(4, duration: 0.14)
                SpringKeyframe(0, duration: 0.4, spring: .bouncy)
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .animation(.snappy, value: count)
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}
