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
            window.title = "Réglages d’Encoche"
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
                }

                Section {
                    Toggle("Afficher les notifications macOS dans l'encoche", isOn: $settings.mirrorSystemNotifications)
                    Toggle("Masquer les bannières de macOS", isOn: $settings.hideSystemBanners)
                        .disabled(!settings.mirrorSystemNotifications)
                    Toggle("Seulement sur l'écran principal", isOn: $settings.notificationsOnPrimaryScreenOnly)
                    PermissionRow(
                        title: "Accès complet au disque",
                        detail: notifications.access == .unavailable
                            ? "Base des notifications introuvable : Encoche lit les bannières à la place."
                            : "Pour lire les notifications des autres apps.",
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
                } header: {
                    Text("Écran de verrouillage")
                } footer: {
                    Text("Un cadenas dans l'encoche et la musique en cours quand le Mac est verrouillé.")
                }
                .onChange(of: settings.lockSound) { settings.lockSound.play() }
                .onChange(of: settings.unlockSound) { settings.unlockSound.play() }

                Section {
                    Toggle("Claude Code au travail", isOn: $settings.showClaudeActivity)
                    Toggle("Téléchargements", isOn: $settings.showDownloadActivity)
                    Toggle("Réunion dans moins de 10 minutes", isOn: $settings.showMeetingActivity)
                    Toggle("Mode Concentration", isOn: $settings.showFocusActivity)
                    Toggle("Appareils Bluetooth (AirPods…)", isOn: $settings.showBluetoothActivity)
                    Toggle("Batterie faible des AirPods", isOn: $settings.airPodsLowBattery)
                    Toggle("AirPods dans l'encoche ouverte", isOn: $settings.showAirPodsChip)
                    Toggle("Fichiers AirDrop sur l'Étagère", isOn: $settings.airDropToShelf)
                    Toggle("App qui s'emballe ou mémoire saturée", isOn: $settings.loadAlerts)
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
                } header: {
                    Text("Visio")
                } footer: {
                    Text(
                        "Un appui sur ⌃⌥M coupe ou réactive le micro ; maintenu micro coupé, il te laisse parler le temps de l'appui. "
                            + "Le mode visio met la musique en pause et range les notifications de macOS sans les afficher pendant l'appel."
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
                        title: "Accessibilité",
                        detail: "Pour les touches volume / luminosité et masquer les bannières.",
                        granted: AXIsProcessTrusted(),
                        action: volume.requestAccessibility
                    )
                } header: {
                    Text("Volume et luminosité")
                }

                Section("Calendrier") {
                    PermissionRow(
                        title: "Accès au calendrier",
                        detail: "Agenda du jour et rappels de réunion.",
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
                            StatusLabel(granted: false, text: "Claude Code introuvable")
                        } else if ask.needsLogin {
                            StatusLabel(granted: false, text: "Lance `claude` puis /login")
                        } else {
                            StatusLabel(granted: true, text: "Via ton abonnement")
                        }
                    }
                } header: {
                    Text("Claude")
                }

                ClickUpSettingsSection()

                FocusGuardSettingsSection()

                Section("À propos") {
                    LabeledContent(
                        "Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    Button("Quitter Encoche", role: .destructive) { NSApp.terminate(nil) }
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 480, minHeight: 560)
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

/// ClickUp : le jeton personnel de l'API, gardé dans le Trousseau.
private struct ClickUpSettingsSection: View {
    @Environment(ClickUpController.self) private var clickUp
    @Environment(AppSettings.self) private var settings
    @State private var token = ""

    var body: some View {
        @Bindable var settings = settings
        Section {
            if clickUp.hasToken {
                LabeledContent("Compte") {
                    if case .failed(let message) = clickUp.state {
                        StatusLabel(granted: false, text: message)
                    } else {
                        StatusLabel(granted: true, text: clickUp.userName ?? "Relié")
                    }
                }
                Toggle("Prévenir 5 min avant l'heure d'une tâche", isOn: $settings.clickUpDueAlerts)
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
                "Quand l'app ClickUp est ouverte : un onglet avec tes tâches du jour, en retard et en cours (et un champ pour en créer), et les mêmes sur l'Accueil."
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
                StatusLabel(granted: true, text: "Autorisé")
            } else {
                Button("Autoriser…", action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

private struct StatusLabel: View {
    let granted: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(granted ? .green : .orange)
    }
}
