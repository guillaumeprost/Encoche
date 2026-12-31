import AppKit
import SwiftUI

/// Fenêtre de réglages : une barre latérale de panneaux, comme Réglages Système.
@MainActor
final class SettingsWindowController {
    private let services: AppServices
    private let navigation = SettingsNavigation()
    private var window: NSWindow?

    init(services: AppServices) {
        self.services = services
    }

    /// Ouvre la fenêtre, sur ce panneau s'il est donné (sinon sur le dernier affiché).
    func show(_ pane: SettingsPane? = nil) {
        if let pane { navigation.pane = pane }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environment(navigation).environment(services))
            hosting.sizingOptions = [.minSize]
            hosting.sceneBridgingOptions = [.title, .toolbars]
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "Réglages d’Encoche")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 760, height: 620))
            window.center()
            window.setFrameAutosaveName("Settings")
            self.window = window
        }
        // App sans icône dans le Dock : il faut l'activer pour passer la fenêtre devant.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @Environment(SettingsNavigation.self) private var navigation
    @Environment(SystemNotificationWatcher.self) private var notifications

    var body: some View {
        @Bindable var navigation = navigation
        NavigationSplitView {
            List(selection: Binding(get: { navigation.pane }, set: { if let pane = $0 { navigation.pane = pane } })) {
                ForEach(SettingsPane.groups) { group in
                    if let title = group.title {
                        Section(title) { rows(group.panes) }
                    } else {
                        Section { rows(group.panes) }
                    }
                }
            }
            .toolbar(removing: .sidebarToggle)
            .frame(minWidth: 215)
            .navigationSplitViewColumnWidth(min: 215, ideal: 215, max: 260)
        } detail: {
            Form { content(navigation.pane) }
                .formStyle(.grouped)
                // Chaque panneau repart du haut.
                .id(navigation.pane)
                .navigationTitle(navigation.pane.title)
        }
        .frame(minWidth: 700, minHeight: 480)
        .background {
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                Color.clear.onChange(of: AXIsProcessTrusted(), initial: true) { navigation.accessibilityGranted = $1 }
            }
        }
    }

    private func rows(_ panes: [SettingsPane]) -> some View {
        ForEach(panes) { pane in
            Label {
                Text(pane.title)
            } icon: {
                Image(systemName: pane.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .badge(pane == .permissions && isMissingPermission ? Text("!") : nil)
            .tag(pane)
        }
    }

    private var isMissingPermission: Bool {
        !navigation.accessibilityGranted || notifications.access == .denied
    }

    @ViewBuilder
    private func content(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettings()
        case .tabs: TabSettings()
        case .home: HomeSettings()
        case .activities: ActivitySettings()
        case .notifications: NotificationSettings()
        case .lockScreen: LockScreenSettings()
        case .messages: MessagesSettings()
        case .music: MusicSettings()
        case .calls: CallSettings()
        case .focusGuard: FocusGuardSettings()
        case .connections:
            ClickUpSettingsSection()
            SentrySettingsSection()
        case .claude: ClaudeSettings()
        case .away: AwaySettings()
        case .permissions: PermissionSettings()
        case .about: AboutSettings()
        }
    }
}
