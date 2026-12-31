import AppKit
import SwiftUI

/// Général : démarrage, apparence de l'encoche, gestes et indicateurs.
struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LaunchAtLogin.self) private var launchAtLogin
    @Environment(VolumeController.self) private var volume
    @Environment(SettingsNavigation.self) private var navigation

    var body: some View {
        @Bindable var settings = settings
        Section {
            if launchAtLogin.isInstalledCopy {
                Toggle(
                    "Ouvrir Encoche au démarrage du Mac",
                    isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) }))
            } else {
                Text("Ouverture au démarrage : seulement pour la copie installée dans Applications.")
                    .foregroundStyle(.secondary)
            }
        }

        Section("Apparence") {
            Picker("Encoche ouverte", selection: $settings.notchStyle) {
                ForEach(AppSettings.NotchStyle.allCases) { Text($0.label).tag($0) }
            }
        }

        Section {
            Picker("Largeur de l'encoche ouverte", selection: $settings.externalOpenWidth) {
                ForEach(AppSettings.externalOpenWidths, id: \.self) { width in
                    Text(width.formatted(.percent.precision(.fractionLength(0)))).tag(width)
                }
            }
            Picker("Hauteur de l'Accueil", selection: $settings.externalHomeHeight) {
                ForEach(AppSettings.HomeHeight.allCases) { Text($0.label).tag($0) }
            }
        } header: {
            Text("Écrans externes")
        }

        Section("Commandes") {
            Toggle(isOn: $settings.trackpadGestures) {
                Text("Gestes au trackpad sur l'encoche")
                Text("Deux doigts vers la gauche ou la droite : morceau suivant ou précédent. Vers le haut ou le bas : volume.")
            }
            Toggle(
                "Remplacer les indicateurs de volume et de luminosité",
                isOn: Binding(
                    get: { settings.replaceSystemVolumeHUD },
                    set: {
                        settings.replaceSystemVolumeHUD = $0
                        volume.setReplacesSystemHUD($0)
                    }
                ))
            if settings.replaceSystemVolumeHUD, !navigation.accessibilityGranted { AccessibilityPermissionRow() }
        }
    }
}

/// À propos : version, mises à jour, quitter.
struct AboutSettings: View {
    var body: some View {
        Section {
            LabeledContent(
                "Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
            UpdateSettingsRows()
        }
        Section {
            Button("Quitter Encoche", role: .destructive) { NSApp.terminate(nil) }
        }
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
