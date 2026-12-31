import SwiftUI

/// Autorisations de macOS, et diagnostic de ce qui en dépend.
struct PermissionSettings: View {
    @Environment(CalendarController.self) private var calendar

    var body: some View {
        Section {
            DiskPermissionRow()
            AccessibilityPermissionRow()
            PermissionRow(
                title: String(localized: "Accès au calendrier"),
                detail: String(localized: "Agenda du jour et rappels de réunion."),
                granted: calendar.access == .granted,
                action: calendar.access == .notDetermined ? calendar.requestAccess : calendar.openPrivacySettings
            )
        }
        HealthSettingsSection()
    }
}

/// Diagnostic : chaque mécanisme non documenté de macOS dont dépend Encoche, et son état.
private struct HealthSettingsSection: View {
    @Environment(SystemHealth.self) private var health
    @Environment(SettingsNavigation.self) private var navigation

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
        .onChange(of: navigation.accessibilityGranted, initial: true) { health.run() }
    }
}
