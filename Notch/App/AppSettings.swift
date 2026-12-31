import Foundation
import Observation

/// Réglages partagés par toutes les encoches, persistés dans les UserDefaults.
@Observable
@MainActor
final class AppSettings {
    /// Apparence de l'encoche ouverte.
    enum NotchStyle: String, CaseIterable, Identifiable {
        /// Noir pur, comme l'encoche du Mac.
        case black
        /// Noir en haut, collé à l'encoche du Mac, qui s'éclaircit en verre vers le bas.
        case darkGlass
        /// Liquid Glass de macOS, qui suit l'apparence claire ou sombre.
        case glass

        var id: String { rawValue }
        var label: String {
            switch self {
            case .black: return String(localized: "Noir")
            case .darkGlass: return String(localized: "Verre noir")
            case .glass: return String(localized: "Liquid Glass")
            }
        }
    }

    var notchStyle: NotchStyle = AppSettings.initialNotchStyle() {
        didSet { Self.save(notchStyle.rawValue, as: "notchStyle") }
    }

    /// Largeur de l'encoche ouverte sur les écrans sans encoche physique (écrans externes), souvent
    /// bien plus larges que celui du Mac. Le contenu garde sa taille : il gagne de la place.
    var externalOpenWidth: Double = AppSettings.saved("externalOpenWidth", or: 1.15) {
        didSet { Self.save(externalOpenWidth, as: "externalOpenWidth") }
    }

    static let externalOpenWidths: [Double] = [1, 1.15, 1.3, 1.5]

    /// Hauteur de l'Accueil sur les écrans externes.
    enum HomeHeight: String, CaseIterable, Identifiable {
        case normal
        /// La même part de la hauteur de l'écran que sur l'écran du Mac.
        case likeMac
        case tall

        var id: String { rawValue }

        var label: String {
            switch self {
            case .normal: String(localized: "Normale")
            case .likeMac: String(localized: "Proportionnelle, comme sur le Mac")
            case .tall: String(localized: "Grande")
            }
        }
    }

    var externalHomeHeight = HomeHeight(rawValue: AppSettings.saved("externalHomeHeight", or: "")) ?? .likeMac {
        didSet { Self.save(externalHomeHeight.rawValue, as: "externalHomeHeight") }
    }

    /// L'ancien réglage « Liquid Glass » (oui / non) est repris tel quel.
    private static func initialNotchStyle() -> NotchStyle {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "notchStyle"), let style = NotchStyle(rawValue: raw) { return style }
        return defaults.bool(forKey: "useGlass") ? .glass : .darkGlass
    }

    /// Relayer les notifications de macOS dans l'encoche.
    var mirrorSystemNotifications: Bool = AppSettings.saved("mirrorSystemNotifications", or: true) {
        didSet { Self.save(mirrorSystemNotifications, as: "mirrorSystemNotifications") }
    }

    /// Écran partagé ou enregistré : les notifications n'affichent que l'app d'origine.
    var hideNotificationsWhileSharing: Bool = AppSettings.saved("hideNotificationsWhileSharing", or: true) {
        didSet {
            Self.save(hideNotificationsWhileSharing, as: "hideNotificationsWhileSharing")
            onHideWhileSharingChange?()
        }
    }
    @ObservationIgnored var onHideWhileSharingChange: (@MainActor () -> Void)?

    /// Masquer les bannières de macOS : les notifications n'apparaissent que dans l'encoche.
    var hideSystemBanners: Bool = AppSettings.saved("hideSystemBanners", or: true) {
        didSet { Self.save(hideSystemBanners, as: "hideSystemBanners") }
    }

    /// Montrer les notifications seulement sur l'écran principal (celui de la barre de menus,
    /// choisi dans Réglages Système → Moniteurs), comme macOS.
    var notificationsOnPrimaryScreenOnly: Bool = AppSettings.saved("notificationsOnPrimaryScreenOnly", or: true) {
        didSet { Self.save(notificationsOnPrimaryScreenOnly, as: "notificationsOnPrimaryScreenOnly") }
    }

    /// Remplacer l'indicateur de volume de macOS par celui de l'encoche.
    var replaceSystemVolumeHUD: Bool = AppSettings.saved("replaceSystemVolumeHUD", or: true) {
        didSet { Self.save(replaceSystemVolumeHUD, as: "replaceSystemVolumeHUD") }
    }

    /// Activités en direct autour de l'encoche repliée.
    var showClaudeActivity: Bool = AppSettings.saved("showClaudeActivity", or: true) {
        didSet { Self.save(showClaudeActivity, as: "showClaudeActivity") }
    }

    var showDownloadActivity: Bool = AppSettings.saved("showDownloadActivity", or: true) {
        didSet { Self.save(showDownloadActivity, as: "showDownloadActivity") }
    }

    /// Activités envoyées par d'autres programmes sur `POST /activity` (build, tests, déploiement…).
    var showExternalActivity: Bool = AppSettings.saved("showExternalActivity", or: true) {
        didSet { Self.save(showExternalActivity, as: "showExternalActivity") }
    }

    /// Gestes au trackpad sur l'encoche : morceau suivant ou précédent, volume.
    var trackpadGestures: Bool = AppSettings.saved("trackpadGestures", or: true) {
        didSet { Self.save(trackpadGestures, as: "trackpadGestures") }
    }

    /// Chercher chaque jour une nouvelle version d'Encoche sur GitHub.
    var checkForUpdates: Bool = AppSettings.saved("checkForUpdates", or: true) {
        didSet { Self.save(checkForUpdates, as: "checkForUpdates") }
    }

    var showMeetingActivity: Bool = AppSettings.saved("showMeetingActivity", or: true) {
        didSet { Self.save(showMeetingActivity, as: "showMeetingActivity") }
    }

    /// ⌃⌥M coupe ou réactive le micro de partout ; maintenu, il fait parler micro coupé.
    var muteShortcut: Bool = AppSettings.saved("muteShortcut", or: true) {
        didSet { Self.save(muteShortcut, as: "muteShortcut") }
    }

    /// Pendant une visio : musique en pause et notifications de macOS rangées sans s'afficher.
    var callMode: Bool = AppSettings.saved("callMode", or: true) {
        didSet { Self.save(callMode, as: "callMode") }
    }

    var showFocusActivity: Bool = AppSettings.saved("showFocusActivity", or: true) {
        didSet { Self.save(showFocusActivity, as: "showFocusActivity") }
    }

    var showBluetoothActivity: Bool = AppSettings.saved("showBluetoothActivity", or: true) {
        didSet { Self.save(showBluetoothActivity, as: "showBluetoothActivity") }
    }

    /// Prévenir quand les AirPods (ou un casque) passent sous 20 % puis 10 %.
    var airPodsLowBattery: Bool = AppSettings.saved("airPodsLowBattery", or: true) {
        didSet { Self.save(airPodsLowBattery, as: "airPodsLowBattery") }
    }

    /// Fichiers reçus par AirDrop posés sur l'Étagère, et annoncés dans l'encoche.
    var airDropToShelf: Bool = AppSettings.saved("airDropToShelf", or: true) {
        didSet { Self.save(airDropToShelf, as: "airDropToShelf") }
    }

    /// Prévenir quand la mémoire est saturée, en nommant l'app qui en prend le plus.
    var loadAlerts: Bool = AppSettings.saved("loadAlerts", or: true) {
        didSet { Self.save(loadAlerts, as: "loadAlerts") }
    }

    /// Vu-mètre du micro pendant une visio.
    var micLevelMeter: Bool = AppSettings.saved("micLevelMeter", or: true) {
        didSet { Self.save(micLevelMeter, as: "micLevelMeter") }
    }

    /// AirPods connectés et leur batterie en haut à gauche de l'encoche ouverte.
    var showAirPodsChip: Bool = AppSettings.saved("showAirPodsChip", or: true) {
        didSet { Self.save(showAirPodsChip, as: "showAirPodsChip") }
    }

    /// VPN en haut à gauche de l'encoche ouverte : ceux qui sont connectés, et leurs interrupteurs.
    var showVPNChip: Bool = AppSettings.saved("showVPNChip", or: true) {
        didSet { Self.save(showVPNChip, as: "showVPNChip") }
    }

    /// Réponses toutes faites (WhatsApp et Messages), envoyées d'un clic sous un message.
    static let defaultQuickReplies = [
        "👍", String(localized: "J'arrive"), String(localized: "Je te rappelle"), String(localized: "Merci !"),
    ]
    var whatsAppQuickReplies: [String] =
        UserDefaults.standard.stringArray(forKey: "whatsAppQuickReplies") ?? AppSettings.defaultQuickReplies
    {
        didSet { Self.save(whatsAppQuickReplies, as: "whatsAppQuickReplies") }
    }

    /// Messages WhatsApp non lus dans l'encoche ouverte.
    var showWhatsAppChip: Bool = AppSettings.saved("showWhatsAppChip", or: true) {
        didSet { Self.save(showWhatsAppChip, as: "showWhatsAppChip") }
    }

    /// Vocaux de WhatsApp et Messages transcrits sur le Mac, affichés à la place de « Message vocal ».
    var transcribeVoiceNotes: Bool = AppSettings.saved("transcribeVoiceNotes", or: true) {
        didSet { Self.save(transcribeVoiceNotes, as: "transcribeVoiceNotes") }
    }

    /// Messages non lus de Messages (iMessage, SMS) dans l'encoche ouverte.
    var showMessagesChip: Bool = AppSettings.saved("showMessagesChip", or: true) {
        didSet { Self.save(showMessagesChip, as: "showMessagesChip") }
    }

    /// Mode karaoké de l'onglet Musique : paroles synchronisées sous l'encoche repliée.
    var karaoke: Bool = AppSettings.saved("karaoke", or: false) {
        didSet { Self.save(karaoke, as: "karaoke") }
    }

    /// Direct de Claude Code : ce qu'il fait, sous l'encoche repliée, pendant qu'il travaille.
    var claudeLive: Bool = AppSettings.saved("claudeLive", or: false) {
        didSet { Self.save(claudeLive, as: "claudeLive") }
    }

    /// Briefing du matin par Claude : agenda, tâches et rappels, à la première ouverture du Mac.
    var claudeBriefing: Bool = AppSettings.saved("claudeBriefing", or: true) {
        didSet { Self.save(claudeBriefing, as: "claudeBriefing") }
    }

    /// Prévenir dans l'encoche quelques minutes avant l'heure d'une tâche ClickUp.
    var clickUpDueAlerts: Bool = AppSettings.saved("clickUpDueAlerts", or: true) {
        didSet { Self.save(clickUpDueAlerts, as: "clickUpDueAlerts") }
    }

    /// Colonnes de l'Accueil : leur ordre, et quand montrer la musique et le calendrier.
    var homeOrder: [HomeColumn] = HomeColumn.order(from: AppSettings.saved("homeOrder", or: [])) {
        didSet { Self.save(homeOrder.map(\.rawValue), as: "homeOrder") }
    }

    var homeMusic: HomeColumn.Visibility = .init(rawValue: AppSettings.saved("homeMusic", or: "")) ?? .automatic {
        didSet { Self.save(homeMusic.rawValue, as: "homeMusic") }
    }

    var homeCalendar: HomeColumn.Visibility = .init(rawValue: AppSettings.saved("homeCalendar", or: "")) ?? .automatic {
        didSet { Self.save(homeCalendar.rawValue, as: "homeCalendar") }
    }

    /// Onglet choisi dans la colonne « À suivre ».
    var homePane: HomePane = .init(rawValue: AppSettings.saved("homePane", or: "")) ?? .stack {
        didSet { Self.save(homePane.rawValue, as: "homePane") }
    }

    /// Raccourcis de la maison montrés sur l'Accueil (leurs noms).
    static let maxHomeShortcuts = 4
    private(set) var homeShortcuts: [String] = AppSettings.saved("homeShortcuts", or: []) {
        didSet { Self.save(homeShortcuts, as: "homeShortcuts") }
    }

    /// Ajoute le raccourci à l'Accueil (s'il reste une place), ou l'en retire.
    func toggleHomeShortcut(_ name: String) {
        if homeShortcuts.contains(name) {
            homeShortcuts.removeAll { $0 == name }
        } else if homeShortcuts.count < Self.maxHomeShortcuts {
            homeShortcuts.append(name)
        }
    }

    /// Terminal des nouvelles sessions Claude Code ; `nil` : celui qui est ouvert.
    var sessionTerminal: SessionTerminal? = SessionTerminal(rawValue: AppSettings.saved("sessionTerminal", or: "")) {
        didSet { Self.save(sessionTerminal?.rawValue, as: "sessionTerminal") }
    }

    /// Mails notifiés (Missive, Mail…) dans « À suivre ».
    var stackMail: Bool = AppSettings.saved("stackMail", or: true) {
        didSet { Self.save(stackMail, as: "stackMail") }
    }

    /// Résumé de la journée en tête d'« À suivre », le matin et le soir.
    var stackSummary: Bool = AppSettings.saved("stackSummary", or: true) {
        didSet { Self.save(stackSummary, as: "stackSummary") }
    }

    /// Ville de la météo de l'Accueil ; `nil` : pas de météo.
    var weatherPlace: WeatherPlace? =
        UserDefaults.standard.data(forKey: "weatherPlace").flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
    {
        didSet { Self.save(weatherPlace.flatMap { try? JSONEncoder().encode($0) }, as: "weatherPlace") }
    }

    /// Clique tout seul « Passer » quand YouTube le propose sur une pub (vidéo dans le navigateur).
    var autoSkipYouTubeAds: Bool = AppSettings.saved("autoSkipYouTubeAds", or: false) {
        didSet { Self.save(autoSkipYouTubeAds, as: "autoSkipYouTubeAds") }
    }

    var showTrackChanges: Bool = AppSettings.saved("showTrackChanges", or: true) {
        didSet { Self.save(showTrackChanges, as: "showTrackChanges") }
    }

    /// Écran de verrouillage : cadenas dans l'encoche et lecteur de musique.
    var showOnLockScreen: Bool = AppSettings.saved("showOnLockScreen", or: true) {
        didSet { Self.save(showOnLockScreen, as: "showOnLockScreen") }
    }

    /// Écran allumé (et Mac éveillé) tant que Claude Code travaille ou t'attend.
    var keepAwakeForClaude: Bool = AppSettings.saved("keepAwakeForClaude", or: true) {
        didSet { Self.save(keepAwakeForClaude, as: "keepAwakeForClaude") }
    }

    /// Le faire aussi sur batterie (sinon seulement branché sur secteur).
    var keepAwakeOnBattery: Bool = AppSettings.saved("keepAwakeOnBattery", or: false) {
        didSet { Self.save(keepAwakeOnBattery, as: "keepAwakeOnBattery") }
    }

    /// Éteindre l'écran 3 minutes après que Claude a terminé, si personne n'est devant.
    var screenOffWhenDone: Bool = UserDefaults.standard.object(forKey: "screenOffWhenDone") as? Bool ?? true {
        didSet { UserDefaults.standard.set(screenOffWhenDone, forKey: "screenOffWhenDone") }
    }

    /// Scène plein écran de Claude Code par-dessus l'économiseur d'écran.
    var claudeScreenSaver: Bool = AppSettings.saved("claudeScreenSaver", or: true) {
        didSet { Self.save(claudeScreenSaver, as: "claudeScreenSaver") }
    }

    /// Un son quand une session t'attend ou termine pendant ton absence.
    var awaySound: Bool = AppSettings.saved("awaySound", or: true) {
        didSet { Self.save(awaySound, as: "awaySound") }
    }

    /// Résumé dans l'encoche à ton retour (fin de l'économiseur, déverrouillage).
    var awaySummary: Bool = AppSettings.saved("awaySummary", or: true) {
        didSet { Self.save(awaySummary, as: "awaySummary") }
    }

    /// Au réveil, les sessions que la mise en veille du Mac a coupées.
    var sleepWarning: Bool = AppSettings.saved("sleepWarning", or: true) {
        didSet { Self.save(sleepWarning, as: "sleepWarning") }
    }

    /// Scène de l'économiseur plus sombre la nuit (22 h – 7 h).
    var screenSaverNightDim: Bool = AppSettings.saved("screenSaverNightDim", or: true) {
        didSet { Self.save(screenSaverNightDim, as: "screenSaverNightDim") }
    }

    /// Notification sur le téléphone (ntfy) quand Claude t'attend ou termine pendant ton absence.
    var phoneNotifications: Bool = AppSettings.saved("phoneNotifications", or: false) {
        didSet { Self.save(phoneNotifications, as: "phoneNotifications") }
    }

    /// Une session arrêtée par la limite d'utilisation reprend quand elle est levée.
    var resumeAfterQuota: Bool = AppSettings.saved("resumeAfterQuota", or: true) {
        didSet { Self.save(resumeAfterQuota, as: "resumeAfterQuota") }
    }

    /// Suivre la PR des sessions Claude Code (CI, commentaires, fusion) avec la commande `gh`.
    var claudePRWatch: Bool = AppSettings.saved("claudePRWatch", or: true) {
        didSet { Self.save(claudePRWatch, as: "claudePRWatch") }
    }

    /// Alerte quand deux sessions Claude modifient le même fichier.
    var conflictAlerts: Bool = AppSettings.saved("conflictAlerts", or: true) {
        didSet { Self.save(conflictAlerts, as: "conflictAlerts") }
    }

    /// Journal de Claude dans l'encoche en fin de journée.
    var claudeJournal: Bool = AppSettings.saved("claudeJournal", or: true) {
        didSet { Self.save(claudeJournal, as: "claudeJournal") }
    }

    /// Heure à partir de laquelle le journal s'affiche.
    var claudeJournalHour: Int = AppSettings.saved("claudeJournalHour", or: 18) {
        didSet { Self.save(claudeJournalHour, as: "claudeJournalHour") }
    }

    /// Répondre aux demandes d'autorisation depuis le téléphone (sujet ntfy protégé seulement).
    var phoneApprovals: Bool = AppSettings.saved("phoneApprovals", or: false) {
        didSet { Self.save(phoneApprovals, as: "phoneApprovals") }
    }

    /// Serveur ntfy.
    var phoneServer: String = AppSettings.saved("phoneServer", or: "https://ntfy.sh") {
        didSet { Self.save(phoneServer, as: "phoneServer") }
    }

    /// Sujet ntfy auquel le téléphone est abonné.
    var phoneTopic: String = AppSettings.saved("phoneTopic", or: "") {
        didSet { Self.save(phoneTopic, as: "phoneTopic") }
    }

    var lockScreenMusic: Bool = AppSettings.saved("lockScreenMusic", or: true) {
        didSet { Self.save(lockScreenMusic, as: "lockScreenMusic") }
    }

    var lockScreenActivities: Bool = AppSettings.saved("lockScreenActivities", or: true) {
        didSet { Self.save(lockScreenActivities, as: "lockScreenActivities") }
    }

    var lockSound: LockSound = UserDefaults.standard.string(forKey: "lockSound").flatMap(LockSound.init) ?? .none {
        didSet { Self.save(lockSound.rawValue, as: "lockSound") }
    }

    var unlockSound: LockSound = UserDefaults.standard.string(forKey: "unlockSound").flatMap(LockSound.init) ?? .none {
        didSet { Self.save(unlockSound.rawValue, as: "unlockSound") }
    }

    /// Valeur enregistrée d'un réglage, ou sa valeur par défaut s'il n'a jamais été changé.
    private static func saved<Value>(_ key: String, or fallback: Value) -> Value {
        UserDefaults.standard.object(forKey: key) as? Value ?? fallback
    }

    private static func save(_ value: Any?, as key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    /// Ouvre la fenêtre de réglages, sur un panneau précis au besoin (branché par l'app au lancement).
    @ObservationIgnored var openSettings: (SettingsPane?) -> Void = { _ in }

    /// Dernier onglet ouvert, retrouvé à la prochaine ouverture.
    var tab: NotchTab = UserDefaults.standard.string(forKey: "tab").flatMap(NotchTab.init) ?? .home {
        didSet { Self.save(tab.rawValue, as: "tab") }
    }

    /// Onglets désactivés dans les réglages.
    private(set) var disabledTabs: Set<NotchTab> = NotchTab.disabled(from: AppSettings.saved("disabledTabs", or: [])) {
        didSet { Self.save(disabledTabs.map(\.rawValue).sorted(), as: "disabledTabs") }
    }

    func setTab(_ tab: NotchTab, enabled: Bool) {
        if enabled { disabledTabs.remove(tab) } else { disabledTabs.insert(tab) }
        leaveDisabledTab()
    }

    /// Retour à l'Accueil si l'onglet affiché est désactivé.
    func leaveDisabledTab() {
        if disabledTabs.contains(tab) { tab = .home }
    }

    /// Réglage « Liquid Glass » de macOS (Réglages → Apparence, de Transparent à Teinté),
    /// entre 0 et 1. Le verre SwiftUI d'une fenêtre comme l'encoche ne l'applique pas
    /// de lui-même : on le lit et on teinte le verre en conséquence.
    private(set) var systemGlassTint: Double = AppSettings.readSystemGlassTint()
    private var glassTintObservation: NSKeyValueObservation?

    init() {
        leaveDisabledTab()
        // Suivi en direct quand le curseur bouge dans les Réglages.
        glassTintObservation = UserDefaults.standard.observe(\.NSGlassTintAmount, options: [.new]) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.refreshSystemGlassTint() }
        }
    }

    /// Relit le réglage (aussi appelé à chaque ouverture, par sécurité).
    func refreshSystemGlassTint() {
        let value = Self.readSystemGlassTint()
        if value != systemGlassTint { systemGlassTint = value }
    }

    private static func readSystemGlassTint() -> Double {
        // Valeur absente (réglage jamais touché) : position médiane par défaut.
        guard UserDefaults.standard.object(forKey: "NSGlassTintAmount") != nil else { return 0.5 }
        return min(max(UserDefaults.standard.double(forKey: "NSGlassTintAmount"), 0), 1)
    }
}

extension UserDefaults {
    /// Exposé en KVO pour être notifié des changements faits dans les Réglages.
    /// Le nom doit être celui de la clé de macOS.
    // swift-format-ignore: AlwaysUseLowerCamelCase
    @objc dynamic var NSGlassTintAmount: Double { double(forKey: "NSGlassTintAmount") }
}
