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
        didSet { UserDefaults.standard.set(notchStyle.rawValue, forKey: "notchStyle") }
    }

    /// Largeur de l'encoche ouverte sur les écrans sans encoche physique (écrans externes), souvent
    /// bien plus larges que celui du Mac. Le contenu garde sa taille : il gagne de la place.
    var externalOpenWidth: Double = UserDefaults.standard.object(forKey: "externalOpenWidth") as? Double ?? 1.3 {
        didSet { UserDefaults.standard.set(externalOpenWidth, forKey: "externalOpenWidth") }
    }

    static let externalOpenWidths: [Double] = [1, 1.15, 1.3, 1.5]

    /// L'ancien réglage « Liquid Glass » (oui / non) est repris tel quel.
    private static func initialNotchStyle() -> NotchStyle {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "notchStyle"), let style = NotchStyle(rawValue: raw) { return style }
        return defaults.bool(forKey: "useGlass") ? .glass : .darkGlass
    }

    /// Relayer les notifications de macOS dans l'encoche.
    var mirrorSystemNotifications: Bool = UserDefaults.standard.object(forKey: "mirrorSystemNotifications") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mirrorSystemNotifications, forKey: "mirrorSystemNotifications") }
    }

    /// Écran partagé ou enregistré : les notifications n'affichent que l'app d'origine.
    var hideNotificationsWhileSharing: Bool =
        UserDefaults.standard.object(forKey: "hideNotificationsWhileSharing") as? Bool ?? true
    {
        didSet {
            UserDefaults.standard.set(hideNotificationsWhileSharing, forKey: "hideNotificationsWhileSharing")
            onHideWhileSharingChange?()
        }
    }
    @ObservationIgnored var onHideWhileSharingChange: (@MainActor () -> Void)?

    /// Masquer les bannières de macOS : les notifications n'apparaissent que dans l'encoche.
    var hideSystemBanners: Bool = UserDefaults.standard.object(forKey: "hideSystemBanners") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hideSystemBanners, forKey: "hideSystemBanners") }
    }

    /// Montrer les notifications seulement sur l'écran principal (celui de la barre de menus,
    /// choisi dans Réglages Système → Moniteurs), comme macOS.
    var notificationsOnPrimaryScreenOnly: Bool = UserDefaults.standard.object(forKey: "notificationsOnPrimaryScreenOnly") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notificationsOnPrimaryScreenOnly, forKey: "notificationsOnPrimaryScreenOnly") }
    }

    /// Remplacer l'indicateur de volume de macOS par celui de l'encoche.
    var replaceSystemVolumeHUD: Bool = UserDefaults.standard.object(forKey: "replaceSystemVolumeHUD") as? Bool ?? true {
        didSet { UserDefaults.standard.set(replaceSystemVolumeHUD, forKey: "replaceSystemVolumeHUD") }
    }

    /// Activités en direct autour de l'encoche repliée.
    var showClaudeActivity: Bool = UserDefaults.standard.object(forKey: "showClaudeActivity") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showClaudeActivity, forKey: "showClaudeActivity") }
    }

    var showDownloadActivity: Bool = UserDefaults.standard.object(forKey: "showDownloadActivity") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showDownloadActivity, forKey: "showDownloadActivity") }
    }

    /// Activités envoyées par d'autres programmes sur `POST /activity` (build, tests, déploiement…).
    var showExternalActivity: Bool = UserDefaults.standard.object(forKey: "showExternalActivity") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showExternalActivity, forKey: "showExternalActivity") }
    }

    /// Gestes au trackpad sur l'encoche : morceau suivant ou précédent, volume.
    var trackpadGestures: Bool = UserDefaults.standard.object(forKey: "trackpadGestures") as? Bool ?? true {
        didSet { UserDefaults.standard.set(trackpadGestures, forKey: "trackpadGestures") }
    }

    /// Chercher chaque jour une nouvelle version d'Encoche sur GitHub.
    var checkForUpdates: Bool = UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(checkForUpdates, forKey: "checkForUpdates") }
    }

    var showMeetingActivity: Bool = UserDefaults.standard.object(forKey: "showMeetingActivity") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showMeetingActivity, forKey: "showMeetingActivity") }
    }

    /// ⌃⌥M coupe ou réactive le micro de partout ; maintenu, il fait parler micro coupé.
    var muteShortcut: Bool = UserDefaults.standard.object(forKey: "muteShortcut") as? Bool ?? true {
        didSet { UserDefaults.standard.set(muteShortcut, forKey: "muteShortcut") }
    }

    /// Pendant une visio : musique en pause et notifications de macOS rangées sans s'afficher.
    var callMode: Bool = UserDefaults.standard.object(forKey: "callMode") as? Bool ?? true {
        didSet { UserDefaults.standard.set(callMode, forKey: "callMode") }
    }

    var showFocusActivity: Bool = UserDefaults.standard.object(forKey: "showFocusActivity") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showFocusActivity, forKey: "showFocusActivity") }
    }

    var showBluetoothActivity: Bool = UserDefaults.standard.object(forKey: "showBluetoothActivity") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showBluetoothActivity, forKey: "showBluetoothActivity") }
    }

    /// Prévenir quand les AirPods (ou un casque) passent sous 20 % puis 10 %.
    var airPodsLowBattery: Bool = UserDefaults.standard.object(forKey: "airPodsLowBattery") as? Bool ?? true {
        didSet { UserDefaults.standard.set(airPodsLowBattery, forKey: "airPodsLowBattery") }
    }

    /// Fichiers reçus par AirDrop posés sur l'Étagère, et annoncés dans l'encoche.
    var airDropToShelf: Bool = UserDefaults.standard.object(forKey: "airDropToShelf") as? Bool ?? true {
        didSet { UserDefaults.standard.set(airDropToShelf, forKey: "airDropToShelf") }
    }

    /// Prévenir quand la mémoire est saturée, en nommant l'app qui en prend le plus.
    var loadAlerts: Bool = UserDefaults.standard.object(forKey: "loadAlerts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(loadAlerts, forKey: "loadAlerts") }
    }

    /// Vu-mètre du micro pendant une visio.
    var micLevelMeter: Bool = UserDefaults.standard.object(forKey: "micLevelMeter") as? Bool ?? true {
        didSet { UserDefaults.standard.set(micLevelMeter, forKey: "micLevelMeter") }
    }

    /// AirPods connectés et leur batterie en haut à gauche de l'encoche ouverte.
    var showAirPodsChip: Bool = UserDefaults.standard.object(forKey: "showAirPodsChip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showAirPodsChip, forKey: "showAirPodsChip") }
    }

    /// VPN en haut à gauche de l'encoche ouverte : ceux qui sont connectés, et leurs interrupteurs.
    var showVPNChip: Bool = UserDefaults.standard.object(forKey: "showVPNChip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showVPNChip, forKey: "showVPNChip") }
    }

    /// Réponses toutes faites (WhatsApp et Messages), envoyées d'un clic sous un message.
    static let defaultQuickReplies = [
        "👍", String(localized: "J'arrive"), String(localized: "Je te rappelle"), String(localized: "Merci !"),
    ]
    var whatsAppQuickReplies: [String] =
        UserDefaults.standard.stringArray(forKey: "whatsAppQuickReplies") ?? AppSettings.defaultQuickReplies
    {
        didSet { UserDefaults.standard.set(whatsAppQuickReplies, forKey: "whatsAppQuickReplies") }
    }

    /// Messages WhatsApp non lus dans l'encoche ouverte.
    var showWhatsAppChip: Bool = UserDefaults.standard.object(forKey: "showWhatsAppChip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showWhatsAppChip, forKey: "showWhatsAppChip") }
    }

    /// Vocaux de WhatsApp et Messages transcrits sur le Mac, affichés à la place de « Message vocal ».
    var transcribeVoiceNotes: Bool = UserDefaults.standard.object(forKey: "transcribeVoiceNotes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(transcribeVoiceNotes, forKey: "transcribeVoiceNotes") }
    }

    /// Messages non lus de Messages (iMessage, SMS) dans l'encoche ouverte.
    var showMessagesChip: Bool = UserDefaults.standard.object(forKey: "showMessagesChip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showMessagesChip, forKey: "showMessagesChip") }
    }

    /// Mode karaoké de l'onglet Musique : paroles synchronisées sous l'encoche repliée.
    var karaoke: Bool = UserDefaults.standard.bool(forKey: "karaoke") {
        didSet { UserDefaults.standard.set(karaoke, forKey: "karaoke") }
    }

    /// Direct de Claude Code : ce qu'il fait, sous l'encoche repliée, pendant qu'il travaille.
    var claudeLive: Bool = UserDefaults.standard.bool(forKey: "claudeLive") {
        didSet { UserDefaults.standard.set(claudeLive, forKey: "claudeLive") }
    }

    /// Briefing du matin par Claude : agenda, tâches et rappels, à la première ouverture du Mac.
    var claudeBriefing: Bool = UserDefaults.standard.object(forKey: "claudeBriefing") as? Bool ?? true {
        didSet { UserDefaults.standard.set(claudeBriefing, forKey: "claudeBriefing") }
    }

    /// Prévenir dans l'encoche quelques minutes avant l'heure d'une tâche ClickUp.
    var clickUpDueAlerts: Bool = UserDefaults.standard.object(forKey: "clickUpDueAlerts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(clickUpDueAlerts, forKey: "clickUpDueAlerts") }
    }

    /// Clique tout seul « Passer » quand YouTube le propose sur une pub (vidéo dans le navigateur).
    var autoSkipYouTubeAds: Bool = UserDefaults.standard.object(forKey: "autoSkipYouTubeAds") as? Bool ?? false {
        didSet { UserDefaults.standard.set(autoSkipYouTubeAds, forKey: "autoSkipYouTubeAds") }
    }

    var showTrackChanges: Bool = UserDefaults.standard.object(forKey: "showTrackChanges") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTrackChanges, forKey: "showTrackChanges") }
    }

    /// Écran de verrouillage : cadenas dans l'encoche et lecteur de musique.
    var showOnLockScreen: Bool = UserDefaults.standard.object(forKey: "showOnLockScreen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOnLockScreen, forKey: "showOnLockScreen") }
    }

    /// Écran allumé (et Mac éveillé) tant que Claude Code travaille ou t'attend.
    var keepAwakeForClaude: Bool = UserDefaults.standard.object(forKey: "keepAwakeForClaude") as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepAwakeForClaude, forKey: "keepAwakeForClaude") }
    }

    /// Le faire aussi sur batterie (sinon seulement branché sur secteur).
    var keepAwakeOnBattery: Bool = UserDefaults.standard.object(forKey: "keepAwakeOnBattery") as? Bool ?? false {
        didSet { UserDefaults.standard.set(keepAwakeOnBattery, forKey: "keepAwakeOnBattery") }
    }

    /// Scène plein écran de Claude Code par-dessus l'économiseur d'écran.
    var claudeScreenSaver: Bool = UserDefaults.standard.object(forKey: "claudeScreenSaver") as? Bool ?? true {
        didSet { UserDefaults.standard.set(claudeScreenSaver, forKey: "claudeScreenSaver") }
    }

    /// Un son quand une session t'attend ou termine pendant ton absence.
    var awaySound: Bool = UserDefaults.standard.object(forKey: "awaySound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(awaySound, forKey: "awaySound") }
    }

    /// Résumé dans l'encoche à ton retour (fin de l'économiseur, déverrouillage).
    var awaySummary: Bool = UserDefaults.standard.object(forKey: "awaySummary") as? Bool ?? true {
        didSet { UserDefaults.standard.set(awaySummary, forKey: "awaySummary") }
    }

    /// Au réveil, les sessions que la mise en veille du Mac a coupées.
    var sleepWarning: Bool = UserDefaults.standard.object(forKey: "sleepWarning") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sleepWarning, forKey: "sleepWarning") }
    }

    /// Scène de l'économiseur plus sombre la nuit (22 h – 7 h).
    var screenSaverNightDim: Bool = UserDefaults.standard.object(forKey: "screenSaverNightDim") as? Bool ?? true {
        didSet { UserDefaults.standard.set(screenSaverNightDim, forKey: "screenSaverNightDim") }
    }

    /// Notification sur le téléphone (ntfy) quand Claude t'attend ou termine pendant ton absence.
    var phoneNotifications: Bool = UserDefaults.standard.object(forKey: "phoneNotifications") as? Bool ?? false {
        didSet { UserDefaults.standard.set(phoneNotifications, forKey: "phoneNotifications") }
    }

    /// Une session arrêtée par la limite d'utilisation reprend quand elle est levée.
    var resumeAfterQuota: Bool = UserDefaults.standard.object(forKey: "resumeAfterQuota") as? Bool ?? true {
        didSet { UserDefaults.standard.set(resumeAfterQuota, forKey: "resumeAfterQuota") }
    }

    /// Alerte quand deux sessions Claude modifient le même fichier.
    /// Suivre la PR des sessions Claude Code (CI, commentaires, fusion) avec la commande `gh`.
    var claudePRWatch: Bool = UserDefaults.standard.object(forKey: "claudePRWatch") as? Bool ?? true {
        didSet { UserDefaults.standard.set(claudePRWatch, forKey: "claudePRWatch") }
    }

    var conflictAlerts: Bool = UserDefaults.standard.object(forKey: "conflictAlerts") as? Bool ?? true {
        didSet { UserDefaults.standard.set(conflictAlerts, forKey: "conflictAlerts") }
    }

    /// Journal de Claude dans l'encoche en fin de journée.
    var claudeJournal: Bool = UserDefaults.standard.object(forKey: "claudeJournal") as? Bool ?? true {
        didSet { UserDefaults.standard.set(claudeJournal, forKey: "claudeJournal") }
    }

    /// Heure à partir de laquelle le journal s'affiche.
    var claudeJournalHour: Int = UserDefaults.standard.object(forKey: "claudeJournalHour") as? Int ?? 18 {
        didSet { UserDefaults.standard.set(claudeJournalHour, forKey: "claudeJournalHour") }
    }

    /// Répondre aux demandes d'autorisation depuis le téléphone (sujet ntfy protégé seulement).
    var phoneApprovals: Bool = UserDefaults.standard.object(forKey: "phoneApprovals") as? Bool ?? false {
        didSet { UserDefaults.standard.set(phoneApprovals, forKey: "phoneApprovals") }
    }

    /// Serveur ntfy.
    var phoneServer: String = UserDefaults.standard.string(forKey: "phoneServer") ?? "https://ntfy.sh" {
        didSet { UserDefaults.standard.set(phoneServer, forKey: "phoneServer") }
    }

    /// Sujet ntfy auquel le téléphone est abonné.
    var phoneTopic: String = UserDefaults.standard.string(forKey: "phoneTopic") ?? "" {
        didSet { UserDefaults.standard.set(phoneTopic, forKey: "phoneTopic") }
    }

    var lockScreenMusic: Bool = UserDefaults.standard.object(forKey: "lockScreenMusic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(lockScreenMusic, forKey: "lockScreenMusic") }
    }

    var lockScreenActivities: Bool = UserDefaults.standard.object(forKey: "lockScreenActivities") as? Bool ?? true {
        didSet { UserDefaults.standard.set(lockScreenActivities, forKey: "lockScreenActivities") }
    }

    var lockSound: LockSound = UserDefaults.standard.string(forKey: "lockSound").flatMap(LockSound.init) ?? .none {
        didSet { UserDefaults.standard.set(lockSound.rawValue, forKey: "lockSound") }
    }

    var unlockSound: LockSound = UserDefaults.standard.string(forKey: "unlockSound").flatMap(LockSound.init) ?? .none {
        didSet { UserDefaults.standard.set(unlockSound.rawValue, forKey: "unlockSound") }
    }

    /// Ouvre la fenêtre de réglages (branché par l'app au lancement).
    @ObservationIgnored var openSettings: () -> Void = {}

    /// Dernier onglet ouvert, retrouvé à la prochaine ouverture.
    var tab: NotchTab = UserDefaults.standard.string(forKey: "tab").flatMap(NotchTab.init) ?? .home {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab") }
    }

    /// Réglage « Liquid Glass » de macOS (Réglages → Apparence, de Transparent à Teinté),
    /// entre 0 et 1. Le verre SwiftUI d'une fenêtre comme l'encoche ne l'applique pas
    /// de lui-même : on le lit et on teinte le verre en conséquence.
    private(set) var systemGlassTint: Double = AppSettings.readSystemGlassTint()
    private var glassTintObservation: NSKeyValueObservation?

    init() {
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
