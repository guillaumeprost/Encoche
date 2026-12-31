import SwiftUI

/// État d'un service ou d'une autorisation : coche verte, ou triangle orange.
struct StatusLabel: View {
    let granted: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(granted ? .green : .orange)
    }
}

/// Une autorisation macOS : son état, et un bouton pour la régler si elle manque.
struct PermissionRow: View {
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

/// Accessibilité : dans le panneau Autorisations, et là où une option en dépend.
struct AccessibilityPermissionRow: View {
    @Environment(SettingsNavigation.self) private var navigation
    @Environment(VolumeController.self) private var volume

    var body: some View {
        PermissionRow(
            title: String(localized: "Accessibilité"),
            detail: String(
                localized: "Pour les touches volume et luminosité, masquer les bannières, les pubs YouTube et l'anti-distraction."),
            granted: navigation.accessibilityGranted,
            action: volume.requestAccessibility
        )
    }
}

/// Accès complet au disque : dans le panneau Autorisations, et dans Notifications s'il manque.
struct DiskPermissionRow: View {
    @Environment(SystemNotificationWatcher.self) private var notifications

    var body: some View {
        PermissionRow(
            title: String(localized: "Accès complet au disque"),
            detail: notifications.access == .unavailable
                ? String(localized: "Base des notifications introuvable : Encoche lit les bannières à la place.")
                : String(localized: "Pour lire les notifications des autres apps."),
            granted: notifications.access != .denied,
            action: notifications.openPrivacySettings
        )
    }
}

/// Élément d'une liste modifiable, avec un bouton pour le retirer.
struct RemovableRow: View {
    let title: String
    let symbol: String
    let remove: () -> Void

    var body: some View {
        LabeledContent {
            Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                .buttonStyle(.plain)
                .help("Retirer")
                .accessibilityLabel("Retirer")
        } label: {
            Label(title, systemImage: symbol)
        }
    }
}

/// Saisie d'un jeton d'API, vidée une fois enregistrée.
struct TokenField: View {
    let placeholder: String
    let save: (String) -> Void
    @State private var token = ""

    var body: some View {
        HStack {
            SecureField(placeholder, text: $token, prompt: Text(placeholder))
                .fieldInRow()
                .onSubmit(submit)
            Button("Enregistrer", action: submit)
                .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func submit() {
        save(token)
        token = ""
    }
}

extension View {
    /// Champ seul sur sa ligne. Dans un formulaire groupé, son titre devient une étiquette, sans
    /// texte d'exemple : on le cache (le champ montre son `prompt`) et on dessine le cadre.
    func fieldInRow() -> some View {
        labelsHidden().textFieldStyle(.roundedBorder)
    }
}
