import AppKit
import SwiftUI

/// Fenêtre de réglages : toutes les options, et l'état de chaque autorisation macOS
/// avec un bouton pour la régler.
@MainActor
final class SettingsWindowController {
    private let services: AppServices
    private var window: NSWindow?

    init(services: AppServices) {
        self.services = services
    }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environment(services))
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "Réglages d’Encoche")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 520, height: 640))
            window.center()
            self.window = window
        }
        // App sans icône dans le Dock : il faut l'activer pour passer la fenêtre devant.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @Environment(SystemNotificationWatcher.self) private var notifications
    @Environment(VolumeController.self) private var volume
    @Environment(MeetingController.self) private var meeting
    @Environment(CalendarController.self) private var calendar
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(ClaudeAsk.self) private var ask
    @Environment(ClaudeJournal.self) private var journal

    var body: some View {
        @Bindable var settings = settings
        // Certaines autorisations (Accessibilité) ne préviennent pas quand elles changent :
        // on réévalue l'écran toutes les 2 s tant que la fenêtre est ouverte.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            Form {
                Section("Général") {
                    if launchAtLogin.isInstalledCopy {
                        Toggle(
                            "Ouvrir Encoche au démarrage du Mac",
                            isOn: Binding(
                                get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) }
                            ))
                    } else {
                        Text("Ouverture au démarrage : seulement pour la copie installée dans Applications.")
                            .foregroundStyle(.secondary)
                    }
                    Picker("Encoche ouverte", selection: $settings.notchStyle) {
                        ForEach(AppSettings.NotchStyle.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Largeur sur les écrans externes", selection: $settings.externalOpenWidth) {
                        ForEach(AppSettings.externalOpenWidths, id: \.self) { width in
                            Text(width.formatted(.percent.precision(.fractionLength(0)))).tag(width)
                        }
                    }
                    .help("Élargit l'encoche ouverte sur les écrans sans encoche, souvent plus larges que celui du Mac.")
                    Toggle("Gestes au trackpad sur l'encoche", isOn: $settings.trackpadGestures)
                        .help("Deux doigts vers la gauche ou la droite : morceau suivant ou précédent. Vers le haut ou le bas : volume.")
                }

                Section {
                    Toggle("Afficher les notifications macOS dans l'encoche", isOn: $settings.mirrorSystemNotifications)
                    Toggle("Masquer les bannières de macOS", isOn: $settings.hideSystemBanners)
                        .disabled(!settings.mirrorSystemNotifications)
                    Toggle("Seulement sur l'écran principal", isOn: $settings.notificationsOnPrimaryScreenOnly)
                    PermissionRow(
                        title: String(localized: "Accès complet au disque"),
                        detail: notifications.access == .unavailable
                            ? String(localized: "Base des notifications introuvable : Encoche lit les bannières à la place.")
                            : String(localized: "Pour lire les notifications des autres apps."),
                        granted: notifications.access != .denied,
                        action: notifications.openPrivacySettings
                    )
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Une bannière n'est masquée qu'une fois relayée dans l'encoche : rien ne se perd.")
                }

                Section {
                    Toggle("Afficher sur l'écran de verrouillage", isOn: $settings.showOnLockScreen)
                    Toggle("Activités en direct (minuteur, Claude, réunion…)", isOn: $settings.lockScreenActivities)
                        .disabled(!settings.showOnLockScreen)
                    Toggle("Lecteur de musique", isOn: $settings.lockScreenMusic)
                        .disabled(!settings.showOnLockScreen)
                    Picker("Son de verrouillage", selection: $settings.lockSound) {
                        ForEach(LockSound.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Son de déverrouillage", selection: $settings.unlockSound) {
                        ForEach(LockSound.allCases) { Text($0.label).tag($0) }
                    }
                    LockScreenPreview()
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                } header: {
                    Text("Écran de verrouillage")
                } footer: {
                    Text("Un cadenas dans l'encoche et la musique en cours quand le Mac est verrouillé.")
                }
                .onChange(of: settings.lockSound) { settings.lockSound.play() }
                .onChange(of: settings.unlockSound) { settings.unlockSound.play() }

                Section {
                    Toggle("Claude en plein écran sur l'économiseur", isOn: $settings.claudeScreenSaver)
                    Toggle("Garder l'écran allumé pendant que Claude travaille", isOn: $settings.keepAwakeForClaude)
                    Toggle("Aussi sur batterie", isOn: $settings.keepAwakeOnBattery)
                        .disabled(!settings.keepAwakeForClaude)
                    Toggle("Plus sombre la nuit (22 h – 7 h)", isOn: $settings.screenSaverNightDim)
                        .disabled(!settings.claudeScreenSaver)
                    Toggle("Son quand Claude t'attend ou termine en ton absence", isOn: $settings.awaySound)
                    Toggle("Résumé à ton retour", isOn: $settings.awaySummary)
                    Toggle("Prévenir des sessions coupées par la veille", isOn: $settings.sleepWarning)
                    Toggle("Reprendre après la limite d'utilisation", isOn: $settings.resumeAfterQuota)
                    Toggle("Alerte si deux sessions modifient le même fichier", isOn: $settings.conflictAlerts)
                    Toggle("Suivre la PR de chaque session (CI, commentaires)", isOn: $settings.claudePRWatch)
                    Picker("Terminal des nouvelles sessions", selection: $settings.sessionTerminal) {
                        Text("Celui qui est ouvert").tag(SessionTerminal?.none)
                        ForEach(SessionTerminal.installed) { Text($0.name).tag(SessionTerminal?.some($0)) }
                    }
                    .help("Dans Warp, la commande est collée : valide-la avec Entrée.")
                    Toggle("Journal en fin de journée", isOn: $settings.claudeJournal)
                    Stepper("À partir de \(settings.claudeJournalHour) h", value: $settings.claudeJournalHour, in: 12...23)
                        .disabled(!settings.claudeJournal)
                    Button("Voir le journal du jour") { journal.show() }
                } header: {
                    Text("Pendant que Claude travaille")
                } footer: {
                    Text(
                        "Le Mac ne se met pas en veille (Claude serait mis en pause) et l'économiseur montre son travail : tâche en cours, plan, temps écoulé. Le reste du temps, il remplace l'économiseur de macOS (mascotte endormie, dernières sessions). L'écran peut s'éteindre 3 minutes après la fin. Fermer l'écran du MacBook le met quand même en veille."
                    )
                }

                PhoneSettingsSection()

                Section {
                    Toggle("Claude Code au travail", isOn: $settings.showClaudeActivity)
                    Toggle("Téléchargements", isOn: $settings.showDownloadActivity)
                    Toggle("Réunion dans moins de 10 minutes", isOn: $settings.showMeetingActivity)
                    Toggle("Mode Concentration", isOn: $settings.showFocusActivity)
                    Toggle("Appareils Bluetooth (AirPods…)", isOn: $settings.showBluetoothActivity)
                    Toggle("Batterie faible des AirPods", isOn: $settings.airPodsLowBattery)
                    Toggle("AirPods dans l'encoche ouverte", isOn: $settings.showAirPodsChip)
                    Toggle("VPN dans l'encoche ouverte", isOn: $settings.showVPNChip)
                    Toggle("Fichiers AirDrop sur l'Étagère", isOn: $settings.airDropToShelf)
                    Toggle("Activités envoyées par tes scripts", isOn: $settings.showExternalActivity)
                    Toggle("Mémoire saturée", isOn: $settings.loadAlerts)
                    Toggle("Titre du morceau suivant", isOn: $settings.showTrackChanges)
                } header: {
                    Text("Activités en direct")
                } footer: {
                    Text("Affichées autour de l'encoche repliée, comme la musique, la caméra et le micro.")
                }

                Section {
                    Toggle(
                        "Raccourci ⌃⌥M pour couper le micro",
                        isOn: Binding(
                            get: { settings.muteShortcut },
                            set: {
                                settings.muteShortcut = $0
                                meeting.setShortcutEnabled($0)
                            }
                        ))
                    Toggle("Mode visio automatique", isOn: $settings.callMode)
                    Toggle("Vu-mètre du micro", isOn: $settings.micLevelMeter)
                    Toggle("Masquer les notifications pendant un partage d'écran", isOn: $settings.hideNotificationsWhileSharing)
                } header: {
                    Text("Visio")
                } footer: {
                    Text(
                        "Un appui sur ⌃⌥M coupe ou réactive le micro ; maintenu micro coupé, il te laisse parler le temps de l'appui. Le mode visio met la musique en pause et range les notifications de macOS sans les afficher pendant l'appel. Quand ton écran est partagé ou enregistré, les notifications n'affichent que le nom de l'app : ni expéditeur, ni message, ni photo."
                    )
                }

                Section {
                    Toggle("Passer les pubs YouTube automatiquement", isOn: $settings.autoSkipYouTubeAds)
                } header: {
                    Text("Vidéos")
                } footer: {
                    Text(
                        "Clique « Passer » dès que YouTube le propose, dans Safari ou Chrome. Sinon, le bouton « Passer la pub » apparaît dans l'onglet Musique. Demande l'accès à l'Accessibilité, et « Autoriser le JavaScript des Apple Events » dans les réglages Développeur du navigateur."
                    )
                }

                Section {
                    Toggle(
                        "Remplacer les indicateurs de volume et de luminosité",
                        isOn: Binding(
                            get: { settings.replaceSystemVolumeHUD },
                            set: {
                                settings.replaceSystemVolumeHUD = $0
                                volume.setReplacesSystemHUD($0)
                            }
                        ))
                    PermissionRow(
                        title: String(localized: "Accessibilité"),
                        detail: String(localized: "Pour les touches volume / luminosité et masquer les bannières."),
                        granted: AXIsProcessTrusted(),
                        action: volume.requestAccessibility
                    )
                } header: {
                    Text("Volume et luminosité")
                }

                Section("Calendrier") {
                    PermissionRow(
                        title: String(localized: "Accès au calendrier"),
                        detail: String(localized: "Agenda du jour et rappels de réunion."),
                        granted: calendar.access == .granted,
                        action: calendar.access == .notDetermined ? calendar.requestAccess : calendar.openPrivacySettings
                    )
                }

                Section {
                    LabeledContent("Suivi des sessions") {
                        if claudeCode.hooksInstalled {
                            Button("Désinstaller les hooks", role: .destructive) { claudeCode.uninstallHooks() }
                        } else {
                            Button("Installer les hooks") { claudeCode.installHooks() }
                        }
                    }
                    if let error = claudeCode.hooksError {
                        Text(error).foregroundStyle(.orange)
                    }
                    Toggle(isOn: $settings.claudeBriefing) {
                        Text("Briefing du matin")
                        Text("À la première ouverture du Mac avant midi : ta journée résumée par Claude (agenda, tâches ClickUp, rappels).")
                    }
                    LabeledContent("Questions rapides") {
                        if ask.cliURL == nil {
                            StatusLabel(granted: false, text: String(localized: "Claude Code introuvable"))
                        } else if ask.needsLogin {
                            StatusLabel(granted: false, text: String(localized: "Lance `claude` puis /login"))
                        } else {
                            StatusLabel(granted: true, text: String(localized: "Via ton abonnement"))
                        }
                    }
                } header: {
                    Text("Claude")
                }

                HomeColumnsSettingsSection()

                HomeStackSettingsSection()

                ClickUpSettingsSection()

                WhatsAppSettingsSection()

                FocusGuardSettingsSection()

                HealthSettingsSection()

                Section("À propos") {
                    LabeledContent(
                        "Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    UpdateSettingsRows()
                    Button("Quitter Encoche", role: .destructive) { NSApp.terminate(nil) }
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 560)
    }
}

/// Mises à jour : recherche automatique, état, et installation de la version disponible.
private struct UpdateSettingsRows: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Updater.self) private var updater

    var body: some View {
        @Bindable var settings = settings
        Toggle("Rechercher les mises à jour chaque jour", isOn: $settings.checkForUpdates)
        LabeledContent {
            switch updater.state {
            case .available(let release):
                HStack {
                    Button("Voir") { NSWorkspace.shared.open(release.page) }
                    if updater.canInstall, release.asset != nil {
                        Button("Installer") { updater.install(release) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            case .installing(let step):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(step).foregroundStyle(.secondary)
                }
            case .checking:
                ProgressView().controlSize(.small)
            default:
                Button("Rechercher") { updater.check() }
            }
        } label: {
            Text(statusTitle)
            if let detail = statusDetail { Text(detail) }
        }
    }

    private var statusTitle: String {
        switch updater.state {
        case .available(let release): String(localized: "Encoche \(release.version) est disponible")
        case .upToDate: String(localized: "Encoche est à jour")
        case .failed: String(localized: "Recherche impossible")
        default: String(localized: "Mises à jour")
        }
    }

    private var statusDetail: String? {
        switch updater.state {
        case .failed(let message): return message
        case .available where !updater.canInstall:
            return String(localized: "Installe-la depuis la page de la version, ou git pull puis ./scripts/install.sh.")
        default:
            return updater.lastCheck.map { String(localized: "Dernière recherche : \($0.formatted(date: .abbreviated, time: .shortened))") }
        }
    }
}

/// Diagnostic : chaque mécanisme non documenté de macOS dont dépend Encoche, et son état.
private struct HealthSettingsSection: View {
    @Environment(SystemHealth.self) private var health

    var body: some View {
        Section {
            ForEach(health.checks) { check in
                LabeledContent {
                    switch check.status {
                    case .ok: StatusLabel(granted: true, text: String(localized: "OK"))
                    case .needsPermission(let permission): StatusLabel(granted: false, text: permission)
                    case .broken:
                        Label("Ne répond plus", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                } label: {
                    Text(check.title)
                    if check.status != .ok { Text("Sinon, \(check.impact).") }
                }
            }
            Button("Relancer le diagnostic") { health.run() }
        } header: {
            Text("Diagnostic")
        } footer: {
            Text(
                "Ces fonctions reposent sur des mécanismes internes de macOS. Si une mise à jour en casse un, Encoche te prévient une fois au lancement et continue sans lui."
            )
        }
        .onAppear { health.run() }
    }
}

/// Gardien anti-distraction : les sites et apps qu'il vient fermer.
private struct FocusGuardSettingsSection: View {
    @Environment(FocusGuard.self) private var focusGuard
    @State private var newSite = ""

    var body: some View {
        @Bindable var focusGuard = focusGuard
        Section {
            Toggle("Activer le gardien", isOn: $focusGuard.isEnabled)
            Toggle("Pendant un Pomodoro", isOn: $focusGuard.duringPomodoro)
            Toggle("Pendant un mode Concentration", isOn: $focusGuard.duringFocus)
            ForEach(focusGuard.blockedSites, id: \.self) { site in
                LabeledContent {
                    removeButton { focusGuard.blockedSites.removeAll { $0 == site } }
                } label: {
                    Label(site, systemImage: "globe")
                }
            }
            HStack {
                TextField("Ajouter un site (reddit.com…)", text: $newSite)
                    .onSubmit(addSite)
                Button("Ajouter", action: addSite)
                    .disabled(FocusGuardRules.normalizedDomain(newSite) == nil)
            }
            ForEach(focusGuard.blockedApps, id: \.self) { bundleID in
                LabeledContent {
                    removeButton { focusGuard.blockedApps.removeAll { $0 == bundleID } }
                } label: {
                    Label(FocusGuard.appName(bundleID), systemImage: "app")
                }
            }
            Menu("Ajouter une app ouverte") {
                ForEach(focusGuard.candidateApps, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier ?? "?") {
                        if let id = app.bundleIdentifier { focusGuard.addApp(id) }
                    }
                }
            }
        } header: {
            Text("Gardien anti-distraction")
        } footer: {
            Text(
                "Activé, après 30 secondes sur un site ou une app de la liste, une pince sort de l'encoche pour fermer l'onglet ou l'app. Clique sur elle pour la chasser : elle revient 2 min plus tard si tu y es encore, puis 1 min plus tard, et la troisième fois elle ne se laisse plus chasser. Safari, Chrome, Arc, Brave, Edge, Vivaldi et Opera, grâce à l'autorisation Accessibilité."
            )
        }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
            .buttonStyle(.plain)
    }

    private func addSite() {
        if focusGuard.addSite(newSite) { newSite = "" }
    }
}

/// WhatsApp et Messages : non lus dans l'encoche ouverte, et réponses toutes faites.
private struct WhatsAppSettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @State private var newReply = ""

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Non lus WhatsApp dans l'encoche ouverte", isOn: $settings.showWhatsAppChip)
            Toggle("Non lus Messages dans l'encoche ouverte", isOn: $settings.showMessagesChip)
            Toggle("Transcrire les vocaux (sur le Mac, rien n'est envoyé)", isOn: $settings.transcribeVoiceNotes)
            ForEach(settings.whatsAppQuickReplies, id: \.self) { reply in
                LabeledContent {
                    Button {
                        settings.whatsAppQuickReplies.removeAll { $0 == reply }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                } label: {
                    Label(reply, systemImage: "text.bubble")
                }
            }
            HStack {
                TextField("Ajouter une réponse rapide", text: $newReply)
                    .onSubmit(add)
                Button("Ajouter", action: add)
                    .disabled(trimmed.isEmpty || settings.whatsAppQuickReplies.contains(trimmed))
            }
            if settings.whatsAppQuickReplies != AppSettings.defaultQuickReplies {
                Button("Rétablir les réponses par défaut") {
                    settings.whatsAppQuickReplies = AppSettings.defaultQuickReplies
                }
            }
        } header: {
            Text("WhatsApp et Messages")
        } footer: {
            Text(
                "Au survol d'un message, un champ de réponse et ces réponses rapides apparaissent : un clic envoie. Messages répond aussi dans les groupes, sans s'ouvrir (macOS demande une fois d'autoriser Encoche à piloter Messages) ; WhatsApp, seulement dans les conversations à deux. Sur un message de groupe, la cloche barrée le fait taire une heure."
            )
        }
    }

    private var trimmed: String { newReply.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        guard !trimmed.isEmpty, !settings.whatsAppQuickReplies.contains(trimmed) else { return }
        settings.whatsAppQuickReplies.append(trimmed)
        newReply = ""
    }
}

/// ClickUp : le jeton personnel de l'API, gardé dans le Trousseau.
private struct ClickUpSettingsSection: View {
    @Environment(ClickUpController.self) private var clickUp
    @Environment(AppSettings.self) private var settings
    @State private var token = ""

    var body: some View {
        @Bindable var settings = settings
        @Bindable var clickUp = clickUp
        Section {
            if clickUp.hasToken {
                LabeledContent("Compte") {
                    if case .failed(let message) = clickUp.state {
                        StatusLabel(granted: false, text: message)
                    } else {
                        StatusLabel(granted: true, text: clickUp.userName ?? String(localized: "Relié"))
                    }
                }
                Toggle("Prévenir 5 min avant l'heure d'une tâche", isOn: $settings.clickUpDueAlerts)
                Toggle(isOn: $clickUp.worksWithoutApp) {
                    Text("Même quand l'app ClickUp est fermée")
                    Text("L'onglet et la colonne de l'Accueil restent là ; les tâches s'ouvrent sur le site.")
                }
                Button("Délier ClickUp", role: .destructive) { clickUp.removeToken() }
            } else {
                LabeledContent {
                    Button("Obtenir un jeton…", action: clickUp.openTokenPage)
                } label: {
                    Text("Jeton d'API personnel")
                    Text("Dans ClickUp : Réglages → Apps → API Token (commence par « pk_ »).")
                }
                HStack {
                    SecureField("pk_…", text: $token)
                        .onSubmit(save)
                    Button("Enregistrer", action: save)
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            Text("ClickUp")
        } footer: {
            Text(
                "Quand l'app ClickUp est ouverte : un onglet avec tes tâches du jour, en retard et en cours (à créer, reporter, changer de statut ou chronométrer), l'activité et ses commentaires, le chat, et les mêmes tâches sur l'Accueil."
            )
        }
    }

    private func save() {
        clickUp.setToken(token)
        token = ""
    }
}

/// Une autorisation macOS : son état, et un bouton pour la régler si elle manque.
private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        LabeledContent {
            if granted {
                StatusLabel(granted: true, text: String(localized: "Autorisé"))
            } else {
                Button("Autoriser…", action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

struct StatusLabel: View {
    let granted: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(granted ? .green : .orange)
    }
}

/// Notifications sur le téléphone (ntfy), et réponses à distance sur un sujet protégé.
private struct PhoneSettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ClaudePhone.self) private var phone
    @State private var token = ""
    @State private var replyToken = ""
    @State private var checking = false

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Prévenir mon téléphone pendant mon absence", isOn: $settings.phoneNotifications)
            Group {
                TextField("Serveur", text: $settings.phoneServer)
                HStack {
                    TextField("Sujet", text: $settings.phoneTopic)
                    Button("Générer") { settings.phoneTopic = ClaudePhonePush.randomTopic() }
                    Button("Tester") {
                        phone.push(title: "Encoche", body: String(localized: "Les notifications de Claude arriveront ici."))
                    }
                    .disabled(ClaudePhonePush.url(server: settings.phoneServer, topic: settings.phoneTopic) == nil)
                }
                Toggle("Répondre aux autorisations depuis le téléphone", isOn: $settings.phoneApprovals)
                if settings.phoneApprovals {
                    tokenField(String(localized: "Jeton d'accès ntfy"), text: $token, isSaved: phone.hasToken, kind: .main)
                    tokenField(
                        String(localized: "Jeton de réponse (écriture seule)"), text: $replyToken, isSaved: phone.hasReplyToken,
                        kind: .reply)
                    HStack {
                        Label(phone.protection.label, systemImage: phone.protection == .protected ? "lock.fill" : "lock.open")
                            .foregroundStyle(phone.protection == .protected ? .green : .secondary)
                        Spacer()
                        Button("Vérifier") { run { await phone.verify() } }
                    }
                }
            }
            .disabled(!settings.phoneNotifications || checking)
            // Les boutons déjà envoyés ne valent plus rien.
            .onChange(of: [settings.phoneServer, settings.phoneTopic]) { phone.revoke() }
            .onChange(of: [settings.phoneApprovals, settings.phoneNotifications]) { phone.revoke() }
        } header: {
            Text("Téléphone")
        } footer: {
            Text(
                "Installe l'app ntfy sur ton téléphone et abonne-toi au même sujet. Quand l'économiseur tourne ou que le Mac est verrouillé, tu reçois le nom du projet et ce que Claude demande. Sur ntfy.sh, quiconque connaît le sujet peut lire les messages : garde un sujet généré. Répondre à distance exige un sujet protégé par un jeton (ton propre serveur, ou un sujet réservé), ainsi que le sujet de même nom suivi de « -reponse ». Les boutons contiennent le jeton de réponse : il doit seulement pouvoir écrire sur « -reponse ». Il est inutile si ce sujet est ouvert à tous en écriture seule. Seuls les lectures et modifications dans le projet, les tests et la compilation peuvent être autorisés ; le reste peut seulement être refusé."
            )
        }
    }

    private func tokenField(_ title: String, text: Binding<String>, isSaved: Bool, kind: ClaudePhone.TokenKind) -> some View {
        HStack {
            SecureField(isSaved ? String(localized: "\(title) : enregistré") : title, text: text)
            Button("Enregistrer") {
                run {
                    await phone.setToken(text.wrappedValue, as: kind)
                    text.wrappedValue = ""
                    if phone.protection == .unknown { await phone.verify() }
                }
            }
            .disabled(text.wrappedValue.isEmpty)
            if isSaved { Button("Effacer") { run { await phone.setToken("", as: kind) } } }
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        checking = true
        Task {
            await action()
            checking = false
        }
    }
}
