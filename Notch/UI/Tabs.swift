import SwiftUI

enum NotchTab: String, CaseIterable {
    case home
    case messages
    case calendar
    case reminders
    case clickUp
    case music
    case house
    case shelf
    case clipboard
    case notifications
    case claude

    var symbol: String {
        switch self {
        case .home: "music.note.house"
        case .messages: "message"
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .clickUp: "checkmark.rectangle.stack"
        case .music: "music.note"
        case .house: "square.2.layers.3d"
        case .shelf: "tray.full"
        case .clipboard: "doc.on.clipboard"
        case .notifications: "bell"
        case .claude: "sparkle"
        }
    }

    var label: String {
        switch self {
        case .home: String(localized: "Accueil")
        case .messages: String(localized: "Messages")
        case .calendar: String(localized: "Calendrier")
        case .reminders: String(localized: "Rappels")
        case .clickUp: String(localized: "ClickUp")
        case .music: String(localized: "Musique")
        case .house: String(localized: "Raccourcis")
        case .shelf: String(localized: "Étagère")
        case .clipboard: String(localized: "Presse-papier")
        case .notifications: String(localized: "Notifications")
        case .claude: String(localized: "Claude")
        }
    }

    /// Onglets qu'on peut désactiver dans les réglages : tous sauf l'Accueil, où l'on revient toujours.
    static let optional = allCases.filter { $0 != .home }

    /// Onglets désactivés, tels qu'enregistrés. Un onglet ajouté plus tard est donc activé.
    static func disabled(from saved: [String]) -> Set<NotchTab> {
        Set(saved.compactMap(NotchTab.init)).intersection(optional)
    }

    /// Onglets de la barre. Un onglet désactivé n'y est que pendant qu'il est affiché, quand une action
    /// y a mené (fichier déposé, notification de Claude…).
    static func shown(disabled: Set<NotchTab>, current: NotchTab, isAvailable: (NotchTab) -> Bool) -> [NotchTab] {
        allCases.filter { isAvailable($0) && (!disabled.contains($0) || $0 == current) }
    }
}

/// Bandeau du haut de l'encoche ouverte, de part et d'autre de l'encoche :
/// onglets à gauche, actions de l'onglet courant à droite.
struct TopBar: View {
    @Environment(NotchViewModel.self) private var vm
    @Environment(AppSettings.self) private var settings
    @Environment(ClipboardController.self) private var clipboard
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(AlertCenter.self) private var alerts
    @Environment(ShelfController.self) private var shelf
    @Environment(MusicController.self) private var music
    @Environment(ClickUpController.self) private var clickUp
    @Environment(AppPresence.self) private var presence
    @Environment(IMessage.self) private var iMessage
    @Environment(WhatsApp.self) private var whatsApp
    @Environment(SmartStackModel.self) private var stack
    @Environment(MessagesInbox.self) private var inbox

    private var hasUnreadMessages: Bool {
        iMessage.unread + whatsApp.unread > 0
            || inbox.social(history: alerts.history, lastActivated: stack.lastActivated, now: Date()).contains { $0.unread > 0 }
    }

    /// Onglets affichés : ceux d'une app (Calendrier, Rappels, Musique, Claude, ClickUp)
    /// seulement pendant qu'elle est ouverte, et sans ceux désactivés dans les réglages.
    private var visibleTabs: [NotchTab] {
        NotchTab.shown(disabled: settings.disabledTabs, current: settings.tab, isAvailable: presence.isVisible)
    }

    /// Onglets centrés ; avec une encoche physique, répartis de part et d'autre de la caméra.
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                tabs
                // De chaque côté, les boutons restent dans la place laissée par les onglets.
                let sideSpace = max((geometry.size.width - tabsWidth) / 2 - 8, 0)
                HStack(spacing: 4) {
                    // Minuteur, Sidecar et Concentration à gauche.
                    StatusChips()
                        .frame(maxWidth: sideSpace, alignment: .leading)
                    Spacer()
                    actions
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self, of: \.size.width) { actionsWidth = $0 }
                        .frame(maxWidth: sideSpace, alignment: .trailing)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .foregroundStyle(.primary)
        .animation(.snappy(duration: 0.2), value: settings.tab)
        .animation(.snappy(duration: 0.2), value: visibleTabs)
        // Largeurs réelles des puces et des actions : l'encoche ouverte s'adapte à son contenu.
        .background(alignment: .leading) {
            // Puces dans leur version complète, même quand elles s'affichent compactées.
            StatusChips()
                .fixedSize()
                .hidden()
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { chipsWidth = $0 }
        }
        .onChange(of: requiredWidth, initial: true) { vm.topBarWidth = requiredWidth }
        .task {
            // Pour les non-lus de Messenger et d'Instagram, quel que soit l'onglet.
            while !Task.isCancelled {
                inbox.refreshShared()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    @State private var chipsWidth: CGFloat = 0
    @State private var actionsWidth: CGFloat = 0

    /// Largeur dont la barre a besoin : les onglets au centre, et de chaque côté la place du plus
    /// large des deux bords (puces à gauche, actions à droite), puisque les onglets restent centrés.
    private var requiredWidth: CGFloat {
        tabsWidth + 2 * (max(chipsWidth, actionsWidth) + 16)
    }

    /// Avec une encoche physique, les onglets sont répartis en deux moitiés de part et d'autre.
    private var tabsPerSide: Int { (visibleTabs.count + 1) / 2 }
    private var sideWidth: CGFloat { CGFloat(tabsPerSide) * (TabButton.width + 4) }

    /// Largeur occupée au centre par les onglets (et l'encoche physique).
    private var tabsWidth: CGFloat {
        guard vm.hasPhysicalNotch else { return CGFloat(visibleTabs.count) * (TabButton.width + 4) }
        return 2 * sideWidth + vm.notchSize.width + 16
    }

    @ViewBuilder
    private var tabs: some View {
        if vm.hasPhysicalNotch {
            HStack(spacing: 0) {
                tabRow(Array(visibleTabs.prefix(tabsPerSide)))
                    .frame(width: sideWidth, alignment: .trailing)
                Color.clear.frame(width: vm.notchSize.width + 16)
                tabRow(Array(visibleTabs.dropFirst(tabsPerSide)))
                    .frame(width: sideWidth, alignment: .leading)
            }
        } else {
            tabRow(visibleTabs)
        }
    }

    private func tabRow(_ tabs: [NotchTab]) -> some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.self) { tab in
                TabButton(tab: tab, isSelected: settings.tab == tab) { settings.tab = tab }
                    .overlay(alignment: .topTrailing) {
                        if tab == .claude, claudeCode.waitingCount > 0 {
                            Circle().fill(Color.claude).frame(width: 6, height: 6).offset(x: -3, y: 2)
                        } else if tab == .messages, hasUnreadMessages, settings.tab != .messages {
                            Circle().fill(.blue).frame(width: 6, height: 6).offset(x: -3, y: 2)
                        } else if tab == .notifications, alerts.unreadCount > 0, settings.tab != .notifications {
                            Circle().fill(.red).frame(width: 6, height: 6).offset(x: -3, y: 2)
                        }
                    }
            }
        }
    }

    /// Actions de l'onglet courant, au bord droit.
    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 4) {
            // Mini-lecteur, sauf là où le lecteur complet est déjà affiché.
            if music.track != nil, settings.tab != .music, settings.tab != .home {
                MiniMusicControls()
                    .transition(.opacity)
            }
            if settings.tab == .clipboard, !clipboard.items.isEmpty {
                IconButton(symbol: "trash", help: String(localized: "Vider l'historique (les épinglés sont conservés)")) {
                    withAnimation(.snappy) { clipboard.clearUnpinned() }
                }
                .transition(.opacity)
            }
            if settings.tab == .shelf, !shelf.items.isEmpty {
                IconButton(symbol: "airplayaudio", help: String(localized: "Tout envoyer par AirDrop")) { shelf.airDrop(shelf.items) }
                    .transition(.opacity)
                IconButton(symbol: "trash", help: String(localized: "Vider l'étagère (les fichiers ne sont pas supprimés)")) {
                    withAnimation(.snappy) { shelf.removeAll() }
                }
                .transition(.opacity)
            }
            if settings.tab == .notifications, !alerts.history.isEmpty {
                IconButton(symbol: "trash", help: String(localized: "Effacer l'historique")) {
                    withAnimation(.snappy) { alerts.clearHistory() }
                }
                .transition(.opacity)
            }
        }
    }
}

private struct TabButton: View {
    static let width: CGFloat = 26

    let tab: NotchTab
    let isSelected: Bool
    let action: () -> Void
    @Environment(MusicController.self) private var music
    @State private var hovering = false

    /// Une vidéo du navigateur (YouTube…) : un bouton lecture plutôt qu'une note de musique.
    private var symbol: String {
        tab == .music && music.isPlayingVideo ? "play.rectangle" : tab.symbol
    }

    var body: some View {
        Button(action: action) {
            Group {
                if tab == .claude {
                    // Le petit personnage de Claude Code plutôt qu'un symbole.
                    ClaudeMascot(mood: .idle, color: .primary)
                        .frame(width: 17)
                } else if tab == .clickUp {
                    ClickUpLogo().frame(width: 15, height: 15)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: Self.width, height: 22)
            .glassButton(in: Capsule(), tint: isSelected ? .primary.opacity(0.12) : nil, isShown: isSelected || hovering)
            .opacity(isSelected ? 1 : 0.6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tab.label)
        .onHover { hovering = $0 }
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 22)
                .glassButton(in: Capsule(), isShown: hovering)
                .opacity(hovering ? 1 : 0.6)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

/// Onglet d'accueil : lecteur, calendrier et pile « À suivre » (messages, réunion, Claude, PR, rappels,
/// ClickUp) dans l'ordre choisi ; en dessous, une question à Claude et les raccourcis favoris.
struct HomeTab: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ClaudeAsk.self) private var ask
    @Environment(NotchViewModel.self) private var vm

    var body: some View {
        let columns = vm.homeColumns
        VStack(spacing: 10) {
            HStack(spacing: 20) {
                // Un séparateur entre deux colonnes affichées.
                ForEach(Array(columns.visible.enumerated()), id: \.element) { index, column in
                    if index > 0 { divider }
                    view(for: column)
                        .transition(.opacity)
                }
            }
            if columns.hasBottomRow {
                HStack(spacing: 8) {
                    if columns.claudeField {
                        // Même champ que l'onglet Claude. Par défaut, une nouvelle conversation dans Claude Chat ;
                        // la réponse à une question rapide s'affiche dans l'onglet Claude.
                        @Bindable var ask = ask
                        ClaudeTabField(target: $ask.homeTarget, defaultSession: nil) {
                            ask.target = .quickQuestion
                            settings.tab = .claude
                        }
                    }
                    // Seuls, ils ont la place de montrer leur nom.
                    ForEach(settings.homeShortcuts, id: \.self) { name in
                        FavoriteShortcutButton(name: name, showsName: !columns.claudeField)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func view(for column: HomeColumn) -> some View {
        switch column {
        case .music: ExpandedMusicView(extraHeight: vm.homeTallHeight).frame(width: HomeColumns.musicWidth)
        case .calendar: CalendarView(large: vm.homeTallHeight >= NotchViewModel.largeHomeThreshold)
        // Plus de place (écran externe élargi) : la pile en prend sa part avec le calendrier.
        case .stack: SmartStackColumn().frame(minWidth: HomeColumns.stackWidth, maxWidth: .infinity)
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(.primary.opacity(0.12))
            .frame(width: 1)
            .padding(.vertical, 4)
    }
}
