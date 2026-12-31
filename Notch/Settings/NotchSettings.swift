import SwiftUI

/// Onglets de l'encoche ouverte, à activer un par un.
struct TabSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Section {
            ForEach(NotchTab.optional, id: \.self) { tab in
                Toggle(
                    isOn: Binding(
                        get: { !settings.disabledTabs.contains(tab) },
                        set: { settings.setTab(tab, enabled: $0) })
                ) {
                    Label(tab.label, systemImage: tab.symbol)
                }
            }
        } footer: {
            Text(
                "L'Accueil est toujours affiché. Calendrier, Rappels, ClickUp, Musique et Claude n'apparaissent que s'ils servent : app ouverte, lecture ou session en cours. Un onglet désactivé s'ouvre encore si une action y mène, comme un fichier déposé sur l'encoche."
            )
        }
    }
}

/// Activités en direct : autour de l'encoche repliée, alertes, et pastilles de l'encoche ouverte.
struct ActivitySettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section("Autour de l'encoche repliée") {
            Toggle("Claude Code au travail", isOn: $settings.showClaudeActivity)
            Toggle("Réunion dans moins de 10 minutes", isOn: $settings.showMeetingActivity)
            Toggle("Téléchargements", isOn: $settings.showDownloadActivity)
            Toggle("Mode Concentration", isOn: $settings.showFocusActivity)
            Toggle("Appareils Bluetooth (AirPods…)", isOn: $settings.showBluetoothActivity)
            Toggle("Activités envoyées par tes scripts", isOn: $settings.showExternalActivity)
        }
        Section("Alertes") {
            Toggle("Batterie faible des AirPods", isOn: $settings.airPodsLowBattery)
            Toggle("Mémoire saturée", isOn: $settings.loadAlerts)
        }
        Section("Dans l'encoche ouverte") {
            Toggle("AirPods et leur batterie", isOn: $settings.showAirPodsChip)
            Toggle("VPN", isOn: $settings.showVPNChip)
            Toggle("Fichiers AirDrop sur l'Étagère", isOn: $settings.airDropToShelf)
        }
    }
}

/// Notifications de macOS relayées dans l'encoche.
struct NotificationSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SystemNotificationWatcher.self) private var notifications
    @Environment(SettingsNavigation.self) private var navigation

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Afficher les notifications macOS dans l'encoche", isOn: $settings.mirrorSystemNotifications)
            Toggle(isOn: $settings.hideSystemBanners) {
                Text("Masquer les bannières de macOS")
                Text("Une bannière n'est masquée qu'une fois relayée dans l'encoche : rien ne se perd.")
            }
            .disabled(!settings.mirrorSystemNotifications)
            if settings.mirrorSystemNotifications {
                if notifications.access == .denied { DiskPermissionRow() }
                if settings.hideSystemBanners, !navigation.accessibilityGranted { AccessibilityPermissionRow() }
            }
        }
        Section {
            Toggle("Seulement sur l'écran principal", isOn: $settings.notificationsOnPrimaryScreenOnly)
            Toggle(isOn: $settings.hideNotificationsWhileSharing) {
                Text("Masquer le contenu pendant un partage d'écran")
                Text("Écran partagé ou enregistré : seul le nom de l'app s'affiche.")
            }
        }
    }
}

/// Écran de verrouillage : ce qu'il montre, avec un aperçu, et ses sons.
struct LockScreenSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            LockScreenPreview()
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            Toggle("Afficher sur l'écran de verrouillage", isOn: $settings.showOnLockScreen)
            Toggle("Activités en direct (minuteur, Claude, réunion…)", isOn: $settings.lockScreenActivities)
                .disabled(!settings.showOnLockScreen)
            Toggle("Lecteur de musique", isOn: $settings.lockScreenMusic)
                .disabled(!settings.showOnLockScreen)
        }
        Section("Sons") {
            Picker("Son de verrouillage", selection: $settings.lockSound) {
                ForEach(LockSound.allCases) { Text($0.label).tag($0) }
            }
            .onChange(of: settings.lockSound) { settings.lockSound.play() }
            Picker("Son de déverrouillage", selection: $settings.unlockSound) {
                ForEach(LockSound.allCases) { Text($0.label).tag($0) }
            }
            .onChange(of: settings.unlockSound) { settings.unlockSound.play() }
        }
    }
}
