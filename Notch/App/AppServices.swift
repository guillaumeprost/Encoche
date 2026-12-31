import EventKit
import SwiftUI

/// Services partagés par toutes les encoches (un seul exemplaire pour tous les écrans).
@MainActor
struct AppServices {
    let settings: AppSettings
    let alerts: AlertCenter
    let hud: HUDCenter
    let battery: BatteryMonitor
    let brightness: BrightnessController
    let privacy: PrivacyMonitor
    let downloads: DownloadMonitor
    let bluetooth: BluetoothMonitor
    let vpn: VPNMonitor
    let focus: FocusMonitor
    let sidecar: SidecarController
    let meeting: MeetingController
    let calls: CallMonitor
    let whatsApp: WhatsApp
    let iMessage: IMessage
    let timer: TimerController
    let music: MusicController
    let musicExtras: MusicExtras
    let youTubeAds: YouTubeAds
    let volume: VolumeController
    let calendar: CalendarController
    let reminders: RemindersController
    let clickUp: ClickUpController
    let clickUpChat: ClickUpChat
    let clipboard: ClipboardController
    let shelf: ShelfController
    let airDrop: AirDropWatcher
    let load: LoadMonitor
    let micLevel: MicLevelMonitor
    let presence: AppPresence
    let screenshots: ScreenshotWatcher
    let home: HomeShortcuts
    let smartStack = SmartStackModel()
    let messagesInbox = MessagesInbox()
    let sentry = SentryWatch()
    let weather: WeatherController
    let claudeCode: ClaudeCodeMonitor
    let ask: ClaudeAsk
    let claudeUsage: ClaudeUsage
    let claudeQuota: ClaudeQuota
    let claudeNight: ClaudeNight
    let claudePhone: ClaudePhone
    /// Es-tu devant le Mac ? (économiseur, verrouillage, écran éteint, inactivité, veille)
    let userPresence: UserPresence
    /// Écran allumé, Mac éveillé ou endormi, selon ce que fait Claude Code.
    let claudePower: ClaudePower
    let claudeJournal: ClaudeJournal
    let claudeBriefing: ClaudeBriefing
    let launchAtLogin: LaunchAtLogin
    let systemNotifications: SystemNotificationWatcher
    let bannerSuppressor: BannerSuppressor
    let focusGuard: FocusGuard
    let screenShare: ScreenShareMonitor
    let external: ExternalActivities
    let health: SystemHealth
    let prWatch: ClaudePRWatch
    let updater: Updater

    init() {
        settings = AppSettings()
        alerts = AlertCenter()
        hud = HUDCenter()
        battery = BatteryMonitor()
        battery.hud = hud
        brightness = BrightnessController()
        brightness.hud = hud
        privacy = PrivacyMonitor()
        downloads = DownloadMonitor()
        bluetooth = BluetoothMonitor()
        bluetooth.hud = hud
        let appSettings = settings
        bluetooth.isEnabled = { appSettings.showBluetoothActivity }
        bluetooth.lowBatteryAlertsEnabled = { appSettings.airPodsLowBattery }
        bluetooth.start()
        vpn = VPNMonitor()
        vpn.start()
        focus = FocusMonitor()
        sidecar = SidecarController()
        meeting = MeetingController()
        meeting.privacy = privacy
        meeting.hud = hud
        meeting.setShortcutEnabled(settings.muteShortcut)
        let meetingController = meeting
        privacy.onChange = { meetingController.privacyChanged() }
        calls = CallMonitor()
        calls.alerts = alerts
        calls.privacy = privacy
        whatsApp = WhatsApp()
        iMessage = IMessage()
        timer = TimerController()
        music = MusicController()
        music.hud = hud
        music.announcesTrackChanges = { appSettings.showTrackChanges }
        musicExtras = MusicExtras(music: music)
        youTubeAds = YouTubeAds(music: music)
        youTubeAds.autoSkip = { appSettings.autoSkipYouTubeAds }
        youTubeAds.start()
        volume = VolumeController()
        // Une seule base EventKit pour le calendrier et les rappels.
        let eventStore = EKEventStore()
        calendar = CalendarController(store: eventStore)
        reminders = RemindersController(store: eventStore)
        clickUp = ClickUpController()
        clickUp.alerts = alerts
        clickUp.dueAlertsEnabled = { appSettings.clickUpDueAlerts }
        // ClickUp fermée : son onglet disparaît, l'encoche rouvrira sur l'Accueil.
        clickUp.onAppQuit = { if appSettings.tab == .clickUp { appSettings.tab = .home } }
        if settings.tab == .clickUp, !clickUp.isActive { settings.tab = .home }
        clickUpChat = ClickUpChat(clickUp: clickUp)
        clickUp.timer = timer
        timer.onEvent = { [weak clickUp] event in clickUp?.timerChanged(event) }
        clipboard = ClipboardController()
        shelf = ShelfController()
        airDrop = AirDropWatcher()
        airDrop.shelf = shelf
        airDrop.alerts = alerts
        airDrop.isEnabled = { appSettings.airDropToShelf }
        airDrop.start()
        load = LoadMonitor()
        load.alerts = alerts
        load.isEnabled = { appSettings.loadAlerts }
        load.start()
        micLevel = MicLevelMonitor()
        micLevel.isEnabled = { appSettings.micLevelMeter }
        screenshots = ScreenshotWatcher()
        home = HomeShortcuts()
        claudeCode = ClaudeCodeMonitor()
        // Activités envoyées par d'autres programmes sur le serveur local (`POST /activity`).
        external = ExternalActivities()
        external.alerts = alerts
        let externalActivities = external
        claudeCode.onActivity = { externalActivities.handle($0) }
        presence = AppPresence(music: music, claudeCode: claudeCode, clickUp: clickUp, settings: settings)
        claudeCode.alerts = alerts
        claudeCode.preferredTerminal = { [settings] in settings.sessionTerminal }
        timer.alerts = alerts
        volume.alerts = alerts
        volume.hud = hud
        volume.brightness = brightness
        calendar.alerts = alerts
        calendar.isInCall = { meetingController.callStart != nil }
        calendar.startMeetingReminders()
        volume.setReplacesSystemHUD(settings.replaceSystemVolumeHUD)
        ask = ClaudeAsk()
        clickUp.ask = ask
        clickUp.claudeCode = claudeCode
        ask.alerts = alerts
        // Un clic sur une notification de session : l'encoche s'ouvrira sur elle, dans l'onglet Claude.
        claudeCode.openInNotch = { [weak ask] id in
            appSettings.tab = .claude
            ask?.target = .session(id)
        }
        // Un clic sur la réponse : l'encoche s'ouvrira sur l'onglet Claude, en question rapide.
        ask.openAnswer = { [weak ask] in
            appSettings.tab = .claude
            ask?.target = .quickQuestion
        }
        claudeUsage = ClaudeUsage()
        claudeQuota = ClaudeQuota()
        claudeQuota.alerts = alerts
        let claudeMonitor = claudeCode
        claudeQuota.watch { claudeMonitor.hasRecentActivity }
        claudeNight = ClaudeNight(claudeCode: claudeCode, quota: claudeQuota, settings: settings, alerts: alerts)
        claudePhone = ClaudePhone(claudeCode: claudeCode, settings: settings)
        let listens = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        userPresence = UserPresence(listens: listens)
        claudePower = ClaudePower(
            claudeCode: claudeCode, night: claudeNight, settings: settings, battery: battery, presence: userPresence,
            alerts: alerts, runs: listens)
        let phone = claudePhone
        Task { await phone.loadTokens() }
        claudeJournal = ClaudeJournal(claudeCode: claudeCode, settings: settings, alerts: alerts)
        prWatch = ClaudePRWatch(claudeCode: claudeCode, settings: settings, alerts: alerts)
        weather = WeatherController(settings: settings)
        let claudeAsk = ask
        calendar.onPrepare = { claudeAsk.ask(ClaudePrompts.meeting($0)) }
        let calendarController = calendar
        let remindersController = reminders
        let clickUpController = clickUp
        claudeBriefing = ClaudeBriefing(
            ask: ask,
            isEnabled: { appSettings.claudeBriefing && claudeAsk.cliURL != nil },
            context: {
                ClaudePrompts.Briefing(
                    events: calendarController.meetings(on: Date()),
                    tasks: clickUpController.isActive ? clickUpController.tasks.map { ClaudePrompts.taskLine($0) } : [],
                    reminders: remindersController.reminders.filter { !$0.isCompleted }.map { ClaudePrompts.reminderLine($0) }
                )
            })
        claudeBriefing.start()
        launchAtLogin = LaunchAtLogin()
        focusGuard = FocusGuard()
        focusGuard.timerController = timer
        focusGuard.focusMonitor = focus
        let focusMonitor = focus
        // Mode visio : les notifications de macOS vont dans l'historique sans s'afficher.
        let callMode = CallMode(music: music, calendar: calendar, isEnabled: { appSettings.callMode })
        meeting.onCallStart = { callMode.callStarted() }
        meeting.onCallEnd = { callMode.callEnded() }
        systemNotifications = SystemNotificationWatcher(
            alerts: alerts, settings: settings, whatsApp: whatsApp, iMessage: iMessage
        ) {
            focusMonitor.activeMode != nil || callMode.isActive
        }

        // Bannières de macOS fermées tant qu'Encoche les relaie : lues dans la base des
        // notifications, sinon dans la bannière elle-même (Accessibilité).
        bannerSuppressor = BannerSuppressor()
        let settings = settings
        let watcher = systemNotifications
        watcher.invitation = { calendarController.invitationAlert(title: $0) }
        bannerSuppressor.isEnabled = { settings.hideSystemBanners && settings.mirrorSystemNotifications }
        bannerSuppressor.beforeClosing = { watcher.pollNow() }
        let callMonitor = calls
        bannerSuppressor.onCallAlerts = { callMonitor.update($0) }
        let alertCenter = alerts
        // Ce que la base n'a pas déjà relayé est lu dans la bannière. Bannière illisible :
        // fermée seulement si la base l'a relayée, pour ne rien perdre.
        bannerSuppressor.relay = { content in
            let (appName, body) = (content.app, content.body)
            guard let title = content.title else { return watcher.access == .granted }
            // macOS l'affiche malgré la Concentration : elle s'affiche aussi dans l'encoche
            // (pas pendant une visio, où macOS ne la fait pas taire et l'encoche, si).
            if focusMonitor.activeMode != nil, alertCenter.presentSilenced(title: title) { return true }
            let bundleID = AppDirectory.bundleID(forName: appName)
            // Messages et WhatsApp n'arrivent souvent que par leur bannière. Deux messages de suite
            // de la même personne sont distincts : le doublon se reconnaît aussi au texte.
            if bundleID == IMessage.bundleID || bundleID == WhatsApp.bundleID {
                guard !alertCenter.hasRecent(title: title, body: body) else { return true }
                if let alert = watcher.messageAlert(from: content) {
                    // Résumé d'un message que la base des notifications a déjà donné en entier.
                    if !alertCenter.hasRecent(title: alert.title, body: alert.body) {
                        alertCenter.post(alert, silently: callMode.isActive)
                    }
                    return true
                }
            }
            guard !alertCenter.hasRecent(title: title) else { return true }
            if bundleID == CalendarController.calendarBundleID,
                let invitation = calendarController.invitationAlert(title: title)
            {
                alertCenter.post(invitation, silently: callMode.isActive)
                return true
            }
            alertCenter.post(
                NotchAlert(
                    icon: bundleID.map { .app(bundleID: $0) } ?? .symbol("bell.fill", .gray),
                    source: appName,
                    title: title,
                    body: body,
                    action: bundleID.map { .openApp(bundleID: $0) }
                ), silently: callMode.isActive)
            return true
        }
        bannerSuppressor.start()
        // Un vocal en cours de lecture garde sa notification affichée.
        VoiceNotes.shared.onPlayingChange = { alertCenter.setEditing($0) }
        VoiceNotes.shared.isTranscriptionEnabled = { settings.transcribeVoiceNotes }

        // Écran partagé : les notifications masquent leur contenu (expéditeur, texte, photo).
        screenShare = ScreenShareMonitor()
        let shareMonitor = screenShare
        let updateHiding: @MainActor @Sendable () -> Void = {
            alertCenter.hidesContent = settings.hideNotificationsWhileSharing && shareMonitor.isSharing
        }
        screenShare.onChange = { _ in updateHiding() }
        settings.onHideWhileSharingChange = updateHiding
        updateHiding()

        // Mécanismes non documentés de macOS : prévient une fois si l'un cesse de répondre.
        health = SystemHealth()
        health.alerts = alerts
        health.notificationAccess = { watcher.access }
        health.openSettings = { settings.openSettings(.permissions) }

        // Nouvelle version sur GitHub : proposée une fois par jour au plus.
        updater = Updater()
        updater.alerts = alerts
        updater.isEnabled = { settings.checkForUpdates }
        updater.start()
    }
}

extension View {
    @MainActor
    func environment(_ services: AppServices) -> some View {
        environment(services.settings)
            .environment(services.alerts)
            .environment(services.hud)
            .environment(services.battery)
            .environment(services.brightness)
            .environment(services.privacy)
            .environment(services.downloads)
            .environment(services.bluetooth)
            .environment(services.vpn)
            .environment(services.focus)
            .environment(services.sidecar)
            .environment(services.meeting)
            .environment(services.calls)
            .environment(services.whatsApp)
            .environment(services.iMessage)
            .environment(services.timer)
            .environment(services.music)
            .environment(services.musicExtras)
            .environment(services.youTubeAds)
            .environment(services.volume)
            .environment(services.calendar)
            .environment(services.reminders)
            .environment(services.clickUp)
            .environment(services.clickUpChat)
            .environment(services.clipboard)
            .environment(services.shelf)
            .environment(services.micLevel)
            .environment(services.presence)
            .environment(services.screenshots)
            .environment(services.home)
            .environment(services.smartStack)
            .environment(services.messagesInbox)
            .environment(services.sentry)
            .environment(services.weather)
            .environment(services.claudeCode)
            .environment(services.ask)
            .environment(services.claudeUsage)
            .environment(services.claudeQuota)
            .environment(services.claudeNight)
            .environment(services.claudePhone)
            .environment(services.claudePower)
            .environment(services.claudeJournal)
            .environment(services.launchAtLogin)
            .environment(services.systemNotifications)
            .environment(services.focusGuard)
            .environment(services.screenShare)
            .environment(services.external)
            .environment(services.health)
            .environment(services.prWatch)
            .environment(services.updater)
    }
}
