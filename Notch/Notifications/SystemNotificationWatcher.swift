import AppKit
import Observation
import SQLite3

/// Relaie dans l'encoche les notifications reçues par macOS.
///
/// macOS n'offre pas d'API pour lire les notifications des autres apps : on lit la
/// base où le Centre de notifications les enregistre (format non documenté, il peut
/// changer avec une mise à jour de macOS — on échoue alors en silence).
/// Cette base est protégée : il faut l'accès complet au disque pour Encoche.
@Observable
@MainActor
final class SystemNotificationWatcher {
    enum Access {
        case granted, denied
        /// Pas de base des notifications (macOS l'a déplacée ou supprimée) : les bannières
        /// sont lues directement (Accessibilité).
        case unavailable
    }

    private static let databaseURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    private static let onboardingKey = "systemNotificationsOnboardingShown"

    private(set) var access: Access = .denied
    /// Lancement de l'app (secondes depuis 2001) : rien d'antérieur n'est affiché.
    private let startDate = Date().timeIntervalSinceReferenceDate - 2

    private let alerts: AlertCenter
    private let settings: AppSettings
    private var db: OpaquePointer?
    /// Repère des notifications déjà vues. macOS réutilise les numéros (`rec_id`) des
    /// notifications supprimées : on suit donc la date de réception, qui ne recule pas,
    /// et l'identifiant unique de chaque notification pour ne jamais l'afficher deux fois.
    private var lastDate: Double = 0
    private var seenIDs: [Data] = []
    private static let seenLimit = 300
    /// Date de réception (secondes depuis 2001), ou de demande si elle n'est pas encore remise.
    private static let dateExpression = "COALESCE(delivered_date, request_date, 0)"
    private var timer: Timer?
    private var appNames: [String: String] = [:]

    /// La Concentration fait taire les notifications : elles vont seulement dans l'historique.
    /// Celles qu'elle laisse passer s'affichent en bannière et sont montrées par le relais des bannières.
    private let isSilenced: () -> Bool
    /// Messages, groupes, réponse et non lus de WhatsApp.
    private let whatsApp: WhatsApp?
    /// Conversations, réponse et non lus de Messages.
    private let iMessage: IMessage?
    /// Invitation de Calendrier sans réponse qui porte ce titre, avec ses boutons.
    @ObservationIgnored var invitation: ((String) -> NotchAlert?)?

    init(
        alerts: AlertCenter, settings: AppSettings, whatsApp: WhatsApp? = nil, iMessage: IMessage? = nil,
        isSilenced: @escaping () -> Bool = { false }
    ) {
        self.alerts = alerts
        self.settings = settings
        self.whatsApp = whatsApp
        self.iMessage = iMessage
        self.isSilenced = isSilenced

        connect()
        if access == .denied { showOnboardingOnce() }

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Base

    private func connect() {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(Self.databaseURL.path, &handle, flags, nil) == SQLITE_OK,
            let latest = Self.latestDate(handle)
        else {
            sqlite3_close(handle)
            access = FileManager.default.fileExists(atPath: Self.databaseURL.path) ? .denied : .unavailable
            return
        }
        db = handle
        // On part de maintenant : pas de rafale avec l'historique au lancement.
        lastDate = latest
        access = .granted
    }

    private var ticks = 0

    private func tick() {
        guard db != nil else {
            // Accès accordé entre-temps dans les Réglages ? On réessaie toutes les 5 s.
            ticks += 1
            if ticks % 5 == 0 { connect() }
            return
        }
        ticks += 1
        if ticks % 2 == 0 { readBadges() }
        guard settings.mirrorSystemNotifications else {
            // Désactivé : on avance le repère pour ne pas tout rejouer en réactivant.
            if let latest = Self.latestDate(db) { lastDate = latest }
            return
        }
        poll()
    }

    /// Lit tout de suite les nouvelles notifications (avant qu'une bannière ne soit fermée).
    func pollNow() {
        guard db != nil, settings.mirrorSystemNotifications else { return }
        poll()
    }

    private func poll() {
        var statement: OpaquePointer?
        // Une seconde de marge : deux notifications peuvent partager la même date ;
        // les identifiants déjà vus évitent les doublons.
        let sql = "SELECT uuid, data, \(Self.dateExpression) AS d FROM record WHERE d >= ? ORDER BY d"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            // Base fermée ou format changé : on se reconnectera.
            sqlite3_close(db)
            db = nil
            access = .denied
            return
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, lastDate - 1)

        while sqlite3_step(statement) == SQLITE_ROW {
            let uuid = Self.blob(statement, column: 0) ?? Data()
            let date = sqlite3_column_double(statement, 2)
            guard !seenIDs.contains(uuid) else { continue }
            remember(uuid)
            lastDate = max(lastDate, date)
            // Notification antérieure au lancement (simple mise à jour d'une ancienne) : on l'ignore.
            guard let data = Self.blob(statement, column: 1), date >= startDate else { continue }
            // Déjà relayée depuis sa bannière (lue avant d'arriver dans la base) : pas de doublon.
            guard let decoded = makeAlert(from: data), !alerts.hasRecent(title: decoded.alert.title, body: decoded.alert.body)
            else { continue }
            if let alias = decoded.alert.aliasTitle, alerts.hasRecent(title: alias, body: decoded.bannerBody) { continue }
            alerts.post(decoded.alert, silently: isSilenced())
        }
    }

    private func remember(_ uuid: Data) {
        seenIDs.append(uuid)
        if seenIDs.count > Self.seenLimit { seenIDs.removeFirst(seenIDs.count - Self.seenLimit) }
    }

    private static func blob(_ statement: OpaquePointer?, column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    /// Date de la notification la plus récente (secondes depuis 2001).
    private static func latestDate(_ db: OpaquePointer?) -> Double? {
        var statement: OpaquePointer?
        let sql = "SELECT IFNULL(MAX(\(dateExpression)), 0) FROM record"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_double(statement, 0)
    }

    /// Pastilles de WhatsApp et de Messages (messages non lus), enregistrées par macOS dans la base.
    private func readBadges() {
        if let whatsApp {
            let badge = badge(of: WhatsApp.bundleID)
            if whatsApp.unread != badge { whatsApp.unread = badge }
        }
        if let iMessage {
            let badge = badge(of: IMessage.bundleID)
            if iMessage.unread != badge { iMessage.unread = badge }
        }
    }

    private func badge(of bundleID: String) -> Int {
        var statement: OpaquePointer?
        let sql = "SELECT IFNULL(badge, 0) FROM app WHERE identifier = ? COLLATE NOCASE"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, bundleID, -1, transient)
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    // MARK: - Décodage

    /// Notification lue, et le texte que montrerait sa bannière (pour reconnaître un doublon).
    private struct Decoded {
        var alert: NotchAlert
        var bannerBody: String?
    }

    private func makeAlert(from data: Data) -> Decoded? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleID = plist["app"] as? String,
            bundleID != Bundle.main.bundleIdentifier,
            let request = plist["req"] as? [String: Any]
        else { return nil }

        if bundleID.caseInsensitiveCompare(WhatsApp.bundleID) == .orderedSame, let whatsApp {
            return makeWhatsAppAlert(WhatsApp.message(from: request), whatsApp: whatsApp)
        }
        if bundleID.caseInsensitiveCompare(IMessage.bundleID) == .orderedSame,
            let alert = iMessageAlert(
                title: request["titl"] as? String, subtitle: request["subt"] as? String,
                body: request["body"] as? String, thread: request["thre"] as? String)
        {
            return Decoded(alert: alert, bannerBody: alert.aliasBody)
        }

        let title = (request["titl"] as? String)?.trimmed
        let subtitle = (request["subt"] as? String)?.trimmed
        let body = (request["body"] as? String)?.trimmed
        guard title?.isEmpty == false || body?.isEmpty == false else { return nil }

        if bundleID == CalendarController.calendarBundleID, let title, let alert = invitation?(title) {
            return Decoded(alert: alert, bannerBody: body)
        }

        let appName = name(of: bundleID)
        let text = [subtitle, body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let alert = NotchAlert(
            icon: .app(bundleID: bundleID),
            source: appName,
            title: title?.isEmpty == false ? title! : appName,
            body: text.isEmpty ? nil : text,
            action: .openApp(bundleID: bundleID)
        )
        return Decoded(alert: alert, bannerBody: body)
    }

    /// Message WhatsApp : le groupe en titre (« Léa : … » en texte), un clic ouvre la
    /// conversation, et un champ permet d'y répondre. Les appels qui sonnent sont montrés
    /// par le suivi des appels (avec Répondre / Refuser), pas ici.
    private func makeWhatsAppAlert(_ message: WhatsApp.Message, whatsApp: WhatsApp) -> Decoded? {
        guard !message.isIncomingCall, let title = message.title ?? message.text else { return nil }
        let phone = message.canReply ? message.phone : nil
        var alert = NotchAlert(
            icon: .app(bundleID: WhatsApp.bundleID),
            source: "WhatsApp",
            title: title,
            body: message.title == nil ? nil : message.body,
            action: phone.flatMap { WhatsApp.chatURL(phone: $0) }.map { .openURL($0) } ?? .openApp(bundleID: WhatsApp.bundleID)
        )
        if message.isGroup, message.group != nil {
            alert.aliasTitle = message.sender
            alert.aliasBody = message.text
        }
        if let thread = message.chatID ?? message.title { alert.threadKey = "whatsapp:\(thread)" }
        alert.canMuteThread = message.isGroup
        alert.avatar = AlertAvatar(
            name: message.sender, isGroup: message.isGroup, handle: message.phone, whatsAppID: message.chatID)
        alert.media = message.media ?? message.chatID.flatMap { WhatsApp.recentMedia(chatID: $0) }
        if let phone {
            let name = message.sender ?? "WhatsApp"
            alert.reply = NotchAlert.Reply(
                placeholder: String(localized: "Répondre à \(name)…"), suggestions: settings.whatsAppQuickReplies
            ) { [weak whatsApp] text in
                switch await whatsApp?.reply(text, phone: phone) {
                case .sent: .sent
                case .drafted: .drafted
                case .failed, nil: .failed
                }
            }
        }
        return Decoded(alert: alert, bannerBody: message.text)
    }

    /// Alerte d'un message lu dans sa bannière (WhatsApp ou Messages) ; `nil` pour une autre app.
    func messageAlert(from content: BannerSuppressor.Content) -> NotchAlert? {
        guard let title = content.title else { return nil }
        guard content.app.localizedCaseInsensitiveContains("WhatsApp") else {
            return iMessageAlert(
                title: title, subtitle: content.subtitle, body: content.body, isSummary: content.isSummary)
        }
        guard let whatsApp else { return nil }
        let message = WhatsApp.message(
            title: title, subtitle: content.subtitle, body: content.body, isSummary: content.isSummary)
        var alert = makeWhatsAppAlert(message, whatsApp: whatsApp)?.alert
        // La même bannière relue ne compte pas deux fois.
        alert?.aliasTitle = title
        alert?.aliasBody = content.body
        return alert
    }

    /// Message de Messages : le groupe en titre (« Léa : … » en texte), un clic ouvre la
    /// conversation, et un champ y répond sans ouvrir Messages (groupes compris).
    ///
    /// Sert aux deux chemins : la base des notifications et, le plus souvent, la bannière.
    func iMessageAlert(
        title: String?, subtitle: String?, body: String?, thread: String? = nil, isSummary: Bool = false
    ) -> NotchAlert? {
        // Photo ou vocal : la notification dit « Pièce jointe » ou « Message audio », que la base
        // ne contient pas ; l'expéditeur, confirmé par Contacts, désigne alors la conversation.
        let inGroup = subtitle?.trimmed.isEmpty == false
        let chat =
            isSummary
            ? IMessage.findSummarizedChat(sender: title)
            : IMessage.findChat(thread: thread, text: body, sender: title, inGroup: inGroup)
                ?? IMessage.findSummarizedChat(sender: title, inGroup: inGroup, withMedia: true)
        guard let iMessage,
            let message = IMessage.message(
                title: title, subtitle: subtitle, body: isSummary ? chat?.text ?? body : body, chat: chat)
        else { return nil }
        let url = message.contact.flatMap(IMessage.chatURL(contact:))
        var alert = NotchAlert(
            icon: .app(bundleID: IMessage.bundleID),
            source: "Messages",
            title: message.title,
            body: message.body,
            action: url.map { .openURL($0) } ?? .openApp(bundleID: IMessage.bundleID)
        )
        alert.aliasTitle = message.bannerTitle
        alert.aliasBody = body?.trimmed
        if let chat = message.chat {
            alert.threadKey = "imessage:\(chat.guid)"
        } else {
            alert.threadKey = "imessage:\(message.title)"
        }
        alert.canMuteThread = message.isGroup
        alert.avatar = AlertAvatar(
            name: message.sender, isGroup: message.isGroup, handle: message.chat?.sender ?? message.contact,
            messagesChatID: message.chat?.guid)
        alert.media = message.chat?.media
        if let chat = message.chat {
            let name = message.isGroup ? message.title : (message.bannerTitle ?? message.title)
            alert.reply = NotchAlert.Reply(
                placeholder: String(localized: "Répondre à \(name)…"), suggestions: settings.whatsAppQuickReplies
            ) { [weak iMessage] text in
                await iMessage?.reply(text, to: chat) == true ? .sent : .failed
            }
        }
        return alert
    }

    private func name(of bundleID: String) -> String {
        if let cached = appNames[bundleID] { return cached }
        let name =
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? bundleID
        appNames[bundleID] = name
        return name
    }

    private func showOnboardingOnce() {
        guard !UserDefaults.standard.bool(forKey: Self.onboardingKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
        alerts.post(
            NotchAlert(
                icon: .symbol("bell.badge.fill", .red),
                source: "Encoche",
                title: String(localized: "Afficher tes notifications ici ?"),
                body: String(localized: "Clique pour autoriser Encoche dans « Accès complet au disque »."),
                action: .run { [weak self] in self?.openPrivacySettings() }
            ))
    }
}

extension String {
    /// Sans espaces autour ni marques de sens d'écriture (U+200E…, fréquentes chez WhatsApp).
    fileprivate var trimmed: String { WhatsApp.clean(self) }
}
