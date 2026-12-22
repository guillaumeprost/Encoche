import AppKit
import Observation
import SwiftUI

/// Une notification affichée dans l'encoche, façon Dynamic Island.
struct NotchAlert: Identifiable {
    enum Icon {
        case app(bundleID: String)
        case symbol(String, Color)
    }

    enum Action {
        case openApp(bundleID: String)
        case openURL(URL)
        case run(@MainActor () -> Void)
    }

    /// Bouton d'action (ex. Autoriser / Refuser une demande de Claude Code).
    struct Button: Identifiable {
        enum Role { case primary, normal, destructive }
        let id = UUID()
        let label: String
        let role: Role
        let action: @MainActor () -> Void
    }

    /// Réponse tapée dans l'encoche (ex. message WhatsApp).
    struct Reply {
        enum Outcome { case sent, drafted, failed }
        let placeholder: String
        /// Réponses toutes faites, envoyées d'un clic (👍, « J'arrive »…).
        var suggestions: [String] = []
        /// Envoie le texte : envoyé, prérempli dans l'app (à envoyer à la main) ou échec
        /// (le champ reste ouvert).
        let send: @MainActor (String) async -> Outcome
    }

    var id = UUID()
    let icon: Icon
    /// Nom de l'app ou du module d'origine.
    let source: String
    var title: String
    var body: String?
    var date = Date()
    var action: Action?
    /// Une notification avec des boutons attend une réponse : elle reste affichée.
    var buttons: [Button] = []
    /// Champ de réponse, montré au survol.
    var reply: Reply?
    /// Autre titre sous lequel la même notification peut arriver (ex. l'expéditeur d'un message
    /// de groupe, affiché sous le nom du groupe) : évite de la relayer deux fois.
    var aliasTitle: String?
    /// Texte sous lequel elle arrive avec ce titre.
    var aliasBody: String?
    /// Photo, vidéo ou vocal joint au message.
    var media: AlertMedia?
    /// Conversation d'origine (ex. `whatsapp:<identifiant>`) : les messages suivants de la même
    /// conversation s'empilent dans cette notification au lieu de défiler un par un.
    var threadKey: String?
    /// Nombre de messages empilés (1 : un seul).
    var stackCount = 1
    /// La conversation peut être mise en silence une heure (groupes WhatsApp).
    var canMuteThread = false
    /// Qui écrit : sa photo ou ses initiales remplacent l'icône de l'app (gardée en pastille).
    var avatar: AlertAvatar?
    /// Ondes autour de l'icône (appel qui sonne).
    var pulses = false

    /// Malgré ses boutons, la notification s'en va seule et reste dans l'historique, où l'on
    /// peut encore répondre (invitation de Calendrier).
    var expires = false

    var isPersistent: Bool { !buttons.isEmpty && !expires }

    /// Largeur disponible pour les boutons, et hauteur d'une rangée avec son espacement.
    static let buttonsWidth: CGFloat = 400
    static let buttonRowHeight: CGFloat = 32

    /// Boutons répartis en rangées : des réponses longues passent à la ligne au lieu d'être coupées.
    var buttonRows: [[Button]] {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        var rows: [[Button]] = []
        var width: CGFloat = 0
        for button in buttons {
            // Marges du bouton (24) et espace entre deux boutons (6).
            let needed = (button.label as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 30
            if rows.isEmpty || width + needed > Self.buttonsWidth {
                rows.append([button])
                width = needed
            } else {
                rows[rows.count - 1].append(button)
                width += needed
            }
        }
        return rows
    }

    /// Version montrée pendant un partage d'écran : l'app d'origine seulement, sans expéditeur,
    /// texte, photo ni champ de réponse. Les boutons restent (une demande de Claude attend).
    var redacted: NotchAlert {
        var copy = self
        copy.title = String(localized: "Notification masquée")
        copy.body = String(localized: "Écran partagé : ouvre l'encoche pour la lire.")
        copy.media = nil
        copy.avatar = nil
        copy.reply = nil
        copy.pulses = false
        return copy
    }
}

/// File d'attente des notifications : une seule affichée à la fois, environ 5 secondes,
/// prolongée tant que la souris est dessus.
@Observable
@MainActor
final class AlertCenter {
    private static let displayDuration: Duration = .seconds(5)
    /// Notification à boutons qui s'en va seule : le temps de lire et de choisir.
    private static let answerableDuration: Duration = .seconds(15)
    private static let afterHoverDuration: Duration = .seconds(2)
    /// Au-delà, une notification restée en file n'a plus d'intérêt.
    private static let maxAge: TimeInterval = 60

    private(set) var current: NotchAlert?

    /// Écran partagé ou enregistré : la notification affichée masque son contenu.
    var hidesContent = false

    /// La notification telle qu'elle s'affiche sous l'encoche (masquée pendant un partage d'écran).
    var displayed: NotchAlert? { hidesContent ? current?.redacted : current }
    /// Notifications reçues, plus récentes d'abord. En mémoire seulement : rien n'est écrit sur le disque.
    private(set) var history: [NotchAlert] = []
    private(set) var unreadCount = 0
    private static let historyLimit = 100
    private var queue: [NotchAlert] = []
    /// Écrans dont la notification est survolée (une encoche par écran).
    private var hoveringSources: Set<ObjectIdentifier> = []
    /// La notification affichée est survolée (elle reste alors à l'écran et se déplie).
    private(set) var isHovered = false
    /// Une réponse est en cours de saisie : la notification reste affichée.
    private(set) var isEditing = false
    private var dismissTask: Task<Void, Never>?

    /// Fichier de l'historique ; `nil` : rien n'est lu ni écrit (tests).
    private let historyURL: URL?

    init(historyURL: URL? = HistoryStore.defaultURL) {
        self.historyURL = historyURL
        if let historyURL { history = HistoryStore.load(from: historyURL) }
    }

    private func saveHistory() {
        if let historyURL { HistoryStore.save(history, to: historyURL) }
    }

    /// Apps dont les notifications relayées sont ignorées jusqu'à une date (doublons).
    private var mutedApps: [String: Date] = [:]

    /// Ignore un moment les notifications relayées d'une app, et retire celles qui viennent
    /// d'arriver : Encoche affiche déjà la même information (ex. fin de tâche de Claude).
    func muteRelayedNotifications(from bundleID: String, for seconds: TimeInterval = 20) {
        mutedApps[bundleID] = Date().addingTimeInterval(seconds)
        let recent = Date().addingTimeInterval(-seconds)
        let isDuplicate: (NotchAlert) -> Bool = { alert in
            if case .app(let id) = alert.icon { return id == bundleID && alert.date > recent }
            return false
        }
        queue.removeAll(where: isDuplicate)
        let before = history.count
        history.removeAll(where: isDuplicate)
        if history.count != before { saveHistory() }
        if let current, isDuplicate(current) { dismiss() }
    }

    /// Notifications tues (mode Concentration) : rangées dans l'historique sans s'afficher.
    private var silencedIDs: Set<UUID> = []

    /// Conversations mises en silence, jusqu'à une date : leurs messages vont dans l'historique.
    private(set) var mutedThreads: [String: Date] = [:]

    /// Fait taire une conversation (groupe trop bavard) : ses messages vont seulement dans
    /// l'historique jusqu'à la fin du délai. Retire aussi ceux qui attendent leur tour.
    func muteThread(_ key: String, for seconds: TimeInterval = 3600) {
        mutedThreads[key] = Date().addingTimeInterval(seconds)
        queue.removeAll { $0.threadKey == key && !$0.isPersistent }
        if current?.threadKey == key { dismiss() }
    }

    func isThreadMuted(_ key: String?) -> Bool {
        guard let key, let until = mutedThreads[key] else { return false }
        if until > Date() { return true }
        mutedThreads[key] = nil
        return false
    }

    /// `silently` : seulement dans l'historique, comme une notification que la Concentration fait taire.
    func post(_ alert: NotchAlert, silently: Bool = false) {
        if case .app(let bundleID) = alert.icon, let until = mutedApps[bundleID], until > Date() { return }
        let silently = silently || isThreadMuted(alert.threadKey)
        // Les demandes qui attendent une réponse n'ont pas leur place dans l'historique.
        if !alert.isPersistent {
            history.insert(alert, at: 0)
            if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
            unreadCount += 1
            saveHistory()
        }
        guard !silently || alert.isPersistent else {
            silencedIDs.insert(alert.id)
            return
        }
        if stack(alert) { return }
        queue.append(alert)
        if current == nil { showNext() }
    }

    /// Empile un message sur la notification de la même conversation, affichée ou en attente :
    /// elle prend le dernier texte et compte les messages. `false` s'il n'y en a pas.
    private func stack(_ alert: NotchAlert) -> Bool {
        guard let key = alert.threadKey, !alert.isPersistent else { return false }
        func merged(into previous: NotchAlert) -> NotchAlert {
            var next = alert
            // Même identifiant : la vue reste en place (texte en cours de saisie gardé).
            next.id = previous.id
            next.stackCount = previous.stackCount + 1
            return next
        }
        if let shown = current, shown.threadKey == key, !shown.isPersistent {
            current = merged(into: shown)
            // Le nouveau message relance l'affichage (sauf survol ou saisie, qui le gardent déjà).
            if hoveringSources.isEmpty, !isEditing { scheduleDismiss(after: Self.displayDuration) }
            return true
        }
        if let index = queue.firstIndex(where: { $0.threadKey == key && !$0.isPersistent }) {
            queue[index] = merged(into: queue[index])
            return true
        }
        return false
    }

    /// Une notification tue s'affiche quand même en bannière (app autorisée pendant la
    /// Concentration, notification urgente) : on l'affiche aussi dans l'encoche.
    /// `false` s'il n'y en a pas avec ce titre il y a moins de `seconds` secondes.
    func presentSilenced(title: String, within seconds: TimeInterval = 10) -> Bool {
        guard
            let alert = history.first(where: {
                silencedIDs.contains($0.id) && ($0.title == title || $0.aliasTitle == title)
                    && Date().timeIntervalSince($0.date) < seconds
            })
        else { return false }
        silencedIDs.remove(alert.id)
        queue.append(alert)
        if current == nil { showNext() }
        return true
    }

    func setHovering(_ hovering: Bool, from source: ObjectIdentifier) {
        let wasHovering = !hoveringSources.isEmpty
        if hovering { hoveringSources.insert(source) } else { hoveringSources.remove(source) }
        let isHovering = !hoveringSources.isEmpty
        if isHovered != isHovering { isHovered = isHovering }
        guard isHovering != wasHovering, let current, !current.isPersistent else { return }
        if isHovering {
            dismissTask?.cancel()
        } else if !isEditing {
            scheduleDismiss(after: Self.afterHoverDuration)
        }
    }

    /// Saisie d'une réponse : la notification ne se ferme pas tant que le champ a le focus.
    func setEditing(_ editing: Bool) {
        guard editing != isEditing else { return }
        isEditing = editing
        guard let current, !current.isPersistent else { return }
        if editing {
            dismissTask?.cancel()
        } else if hoveringSources.isEmpty {
            scheduleDismiss(after: Self.afterHoverDuration)
        }
    }

    /// Une notification avec ce titre est-elle arrivée il y a moins de `seconds` secondes ?
    func hasRecent(title: String, within seconds: TimeInterval = 10) -> Bool {
        history.contains { ($0.title == title || $0.aliasTitle == title) && Date().timeIntervalSince($0.date) < seconds }
    }

    /// Même question, avec le même texte.
    func hasRecent(title: String, body: String?, within seconds: TimeInterval = 10) -> Bool {
        history.contains {
            (($0.title == title && $0.body == body) || ($0.aliasTitle == title && $0.aliasBody == body))
                && Date().timeIntervalSince($0.date) < seconds
        }
    }

    func markAllRead() {
        unreadCount = 0
    }

    func clearHistory() {
        history.removeAll()
        unreadCount = 0
        saveHistory()
    }

    func removeFromHistory(_ alert: NotchAlert) {
        history.removeAll { $0.id == alert.id }
        saveHistory()
    }

    /// Clic sur la notification : on exécute son action (ouvrir l'app…) et on la retire.
    func activate() {
        guard let alert = current, alert.action != nil else { return }
        perform(alert)
        dismiss()
    }

    /// Exécute l'action d'une notification (aussi depuis l'historique).
    func perform(_ alert: NotchAlert) {
        switch alert.action {
        case .openApp(let bundleID):
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        case .openURL(let url):
            NSWorkspace.shared.open(url)
        case .run(let block):
            block()
        case nil:
            break
        }
    }

    /// Clic sur un bouton de la notification.
    /// Demandes (Claude Code…) qui attendent derrière celle affichée.
    var requestsWaiting: Int { queue.filter(\.isPersistent).count }

    /// Passe à la demande suivante ; celle affichée retourne au bout de la file.
    func showNextRequest() {
        guard let current, current.isPersistent, requestsWaiting > 0 else { return }
        dismissTask?.cancel()
        queue.append(current)
        self.current = nil
        showNext()
    }

    func press(_ button: NotchAlert.Button) {
        button.action()
        // Répondu : plus de boutons dans l'historique.
        if let index = history.firstIndex(where: { $0.buttons.contains { $0.id == button.id } }) {
            history[index].buttons = []
        }
        if current?.buttons.contains(where: { $0.id == button.id }) == true { dismiss() }
    }

    /// Remplace une notification affichée ou en file par sa nouvelle version (même identifiant).
    func replace(_ alert: NotchAlert) {
        if current?.id == alert.id {
            current = alert
        } else if let index = queue.firstIndex(where: { $0.id == alert.id }) {
            queue[index] = alert
        }
    }

    /// Retire une notification précise, affichée ou en file (demande tranchée ailleurs).
    func dismiss(alertID: UUID) {
        queue.removeAll { $0.id == alertID }
        if current?.id == alertID { dismiss() }
    }

    func dismiss() {
        dismissTask?.cancel()
        hoveringSources.removeAll()
        isHovered = false
        isEditing = false
        current = nil
        // Laisse l'encoche se replier avant d'afficher la suivante.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            if let self, self.current == nil { self.showNext() }
        }
    }

    private func showNext() {
        queue.removeAll { !$0.isPersistent && Date().timeIntervalSince($0.date) > Self.maxAge }
        guard !queue.isEmpty else { return }
        // Les demandes qui attendent une réponse passent devant.
        let index = queue.firstIndex(where: \.isPersistent) ?? 0
        current = queue.remove(at: index)
        if let current, !current.isPersistent {
            scheduleDismiss(after: current.buttons.isEmpty ? Self.displayDuration : Self.answerableDuration)
        }
    }

    private func scheduleDismiss(after duration: Duration) {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }
}

// MARK: - Persistance de l'historique

/// Historique des notifications enregistré dans Application Support, pour le retrouver
/// après un redémarrage. Les actions internes (ex. ramener une session Claude) ne sont pas
/// enregistrables : seules l'ouverture d'une app ou d'une URL survivent.
enum HistoryStore {
    private struct Stored: Codable {
        var id: UUID
        var appBundleID: String?
        var symbol: String?
        var colorName: String?
        var source: String
        var title: String
        var body: String?
        var date: Date
        var openURL: URL?
        var avatar: AlertAvatar?
    }

    private static let colors: [String: Color] = [
        "claude": .claude, "green": .green, "red": .red, "blue": .blue, "gray": .gray, "orange": .orange,
    ]

    static var defaultURL: URL { URL.appSupport.appendingPathComponent("notifications.json") }

    static func save(_ alerts: [NotchAlert], to url: URL) {
        let stored = alerts.map { alert -> Stored in
            var item = Stored(id: alert.id, source: alert.source, title: alert.title, body: alert.body, date: alert.date)
            item.avatar = alert.avatar
            switch alert.icon {
            case .app(let bundleID): item.appBundleID = bundleID
            case .symbol(let name, let color):
                item.symbol = name
                item.colorName = colors.first { $0.value == color }?.key
            }
            switch alert.action {
            case .openApp(let bundleID): item.appBundleID = item.appBundleID ?? bundleID
            case .openURL(let url): item.openURL = url
            default: break
            }
            return item
        }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load(from url: URL) -> [NotchAlert] {
        guard let data = try? Data(contentsOf: url),
            let stored = try? JSONDecoder().decode([Stored].self, from: data)
        else { return [] }
        return stored.map { item in
            var item = item
            // Anciennes notifications de Messages, attribuées à une extension sans icône.
            if item.appBundleID == "com.apple.messages.AssistantExtension" { item.appBundleID = IMessage.bundleID }
            let icon: NotchAlert.Icon =
                item.appBundleID.map { .app(bundleID: $0) }
                ?? .symbol(item.symbol ?? "bell.fill", item.colorName.flatMap { colors[$0] } ?? .gray)
            let action: NotchAlert.Action? =
                item.openURL.map { .openURL($0) }
                ?? item.appBundleID.map { .openApp(bundleID: $0) }
            return NotchAlert(
                id: item.id, icon: icon, source: item.source, title: item.title,
                body: item.body, date: item.date, action: action, avatar: item.avatar)
        }
    }
}
