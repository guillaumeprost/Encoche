import SwiftUI
import UniformTypeIdentifiers

struct NotchRootView: View {
    @Environment(NotchViewModel.self) private var vm
    @Environment(AppSettings.self) private var settings
    @Environment(MusicController.self) private var music
    @Environment(MusicExtras.self) private var extras
    @Environment(HUDCenter.self) private var hud
    @Environment(PrivacyMonitor.self) private var privacy
    @Environment(MeetingController.self) private var meeting
    @Environment(DownloadMonitor.self) private var downloads
    @Environment(ShelfController.self) private var shelf
    @State private var dropTargeted = false
    @Environment(CalendarController.self) private var calendar
    @Environment(TimerController.self) private var timer
    @Environment(FocusMonitor.self) private var focus
    @Environment(CallMonitor.self) private var calls
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(AlertCenter.self) private var alerts
    @Environment(ClickUpController.self) private var clickUp
    @Environment(FocusGuard.self) private var focusGuard
    @Environment(AppPresence.self) private var presence
    @Environment(ExternalActivities.self) private var external
    /// Apparence du Mac (clair / sombre).
    @Environment(\.colorScheme) private var systemColorScheme

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)
    private let tabTransition = AnyTransition.opacity.combined(with: .scale(scale: 0.97))

    var body: some View {
        let size = vm.shapeSize(
            showsActivity: showsActivity,
            tab: settings.tab
        )
        let shape = NotchShape(topRadius: vm.topRadius, bottomRadius: vm.bottomRadius)

        ZStack(alignment: .top) {
            background(shape)

            if vm.isOpen {
                VStack(spacing: 0) {
                    TopBar()
                        .frame(height: vm.notchSize.height)
                        .padding(.horizontal, 18 + vm.topRadius)

                    ZStack {
                        switch settings.tab {
                        case .home: HomeTab().transition(tabTransition)
                        case .messages: MessagesTab().transition(tabTransition)
                        case .calendar: CalendarTab().transition(tabTransition)
                        case .reminders: RemindersTab().transition(tabTransition)
                        case .clickUp: ClickUpTab().transition(tabTransition)
                        case .music: MusicTab().transition(tabTransition)
                        case .house: HomeControlView().transition(tabTransition)
                        case .shelf: ShelfView().transition(tabTransition)
                        case .clipboard: ClipboardView().transition(tabTransition)
                        case .notifications: NotificationHistoryView().transition(tabTransition)
                        case .claude: ClaudeTab().transition(tabTransition)
                        }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 18)
                    .padding(.horizontal, 24 + vm.topRadius)
                    .animation(.snappy(duration: 0.25), value: settings.tab)
                }
                // Fichiers glissés sur l'encoche ouverte : ils vont sur l'Étagère.
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    receiveDroppedFiles(providers)
                }
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.accentColor.opacity(0.12)))
                            .overlay {
                                Label("Déposer sur l'Étagère", systemImage: "tray.and.arrow.down.fill")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .padding(.horizontal, 18 + vm.topRadius)
                            .padding(.top, vm.notchSize.height + 4)
                            .padding(.bottom, 10)
                            .allowsHitTesting(false)
                    }
                }
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .top))
                            .animation(spring.delay(0.06)),
                        removal: .opacity.animation(.easeOut(duration: 0.12))
                    ))
            } else {
                // L'activité en cours reste affichée en haut quand une notification ou un
                // indicateur (volume…) s'ajoute dessous, comme la Dynamic Island.
                VStack(spacing: 0) {
                    ZStack {
                        if let primary = activities.first {
                            activityView(primary)
                                .padding(.horizontal, vm.topRadius)
                                .id(primary)
                                .transition(.opacity)
                        }
                    }
                    // Les icônes restent de part et d'autre de l'encoche, même sous une notification plus large.
                    .frame(width: vm.notchSize.width + 2 * vm.activitySlotWidth + 2 * vm.topRadius)
                    .frame(height: vm.showsHUD || vm.showsAlert ? vm.notchSize.height : vm.activityHeight)

                    if vm.showsAlert, let alert = alerts.displayed {
                        AlertBannerView(alert: alert)
                            .padding(.horizontal, 16 + vm.topRadius)
                            .padding(.top, 6)
                            .padding(.bottom, 12)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture { alerts.activate() }
                            .id(alert.id)
                            .transition(
                                .asymmetric(
                                    // Le contenu fait sa propre entrée en cascade (AlertBannerView).
                                    insertion: .identity,
                                    removal: .opacity.combined(with: .scale(scale: 0.95, anchor: .top))
                                        .animation(.easeOut(duration: 0.15))
                                ))
                    } else if vm.showsHUD, let kind = hud.current {
                        HUDView(kind: kind)
                            .padding(.horizontal, 14 + vm.topRadius)
                            .frame(height: NotchViewModel.hudHeight)
                            .padding(.bottom, 2)
                            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
                    } else if vm.showsLiveLine, let line = liveLine {
                        Group {
                            switch line {
                            case .lyrics: KaraokeLineView()
                            case .claude: ClaudeLiveLineView()
                            }
                        }
                        .id(line)
                        .padding(.horizontal, 16 + vm.topRadius)
                        .frame(height: NotchViewModel.liveLineHeight)
                        .padding(.bottom, 2)
                        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
                    }
                }
            }
        }
        // En verre, le contenu suit l'apparence du Mac ; sur fond noir (repliée, ou verre
        // désactivé), il reste en style sombre pour rester lisible.
        .environment(\.colorScheme, glassActive && !showsMusicBackdrop ? systemColorScheme : .dark)
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        // Une deuxième activité en même temps : petite bulle à droite, comme sur iPhone.
        .overlay(alignment: .topTrailing) {
            if showsBubble, let second = activities.dropFirst().first {
                // Un peu plus petite que l'encoche, et décollée du haut de l'écran.
                let size = vm.activityHeight - 8
                // Elle se divise depuis le bord de l'encoche (sous l'évasement du haut).
                // À côté des yeux du gardien quand ils sont là.
                MitosisBubble(activity: second, size: size, gap: 6 + vm.topRadius + guardianSlot)
                    .offset(x: size + 6 + guardianSlot, y: 4)
                    .id(second)
                    .transition(
                        .asymmetric(
                            insertion: .identity,
                            removal: .scale(scale: 0.4, anchor: .leading).combined(with: .opacity)
                        ))
            }
        }
        // Le gardien surveille : ses yeux, de part et d'autre de l'encoche repliée. Dessinés
        // derrière elle, ils ne recouvrent rien de ce qu'elle affiche (activités, Claude…).
        .background(alignment: .top) {
            if showsGuardianPeek {
                GuardianPeek(
                    notchWidth: size.width, height: size.height, topRadius: vm.topRadius, bottomRadius: vm.bottomRadius
                )
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.linear(duration: 0.08))))
            }
        }
        .animation(spring, value: showsGuardianPeek)
        .animation(spring, value: guardianSlot)
        .animation(spring, value: activities)
        .contextMenu {
            @Bindable var focusGuard = focusGuard
            Toggle("Gardien anti-distraction", isOn: $focusGuard.isEnabled)
            Button("Réglages…") { settings.openSettings(nil) }
            Divider()
            Button("Quitter Encoche") { NSApp.terminate(nil) }
        }
        // Plein écran : rangée au-dessus du bord, elle redescend avec la barre de menus.
        // …sauf pour montrer une notification.
        .offset(y: vm.isRetracted && !vm.showsAlert ? -(size.height + 24) : 0)
        .animation(.easeInOut(duration: 0.25), value: vm.isRetracted)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(spring, value: vm.isOpen)
        .animation(spring, value: settings.tab)
        .animation(spring, value: vm.showsAlert)
        .animation(spring, value: vm.alertExpanded)
        .animation(spring, value: vm.alertExtraButtonRows)
        .animation(spring, value: vm.alertReplyHeight)
        .animation(spring, value: vm.alertMediaHeight)
        .animation(spring, value: vm.showsHUD)
        // Les observateurs d'état sont portés par une vue vide : une seule chaîne de modificateurs
        // trop longue dépasse le temps de vérification de types du compilateur (CI).
        .background { stateObservers }
        .animation(spring, value: vm.showsLiveLine)
        .animation(spring, value: vm.homeColumns)
        .animation(spring, value: showsActivity)
        .animation(spring, value: claudeCode.needsAttention)
    }

    /// Synchronise le modèle de l'encoche avec les services (HUD, notifications, karaoké…).
    private var stateObservers: some View {
        Color.clear
            .onChange(of: hud.current, initial: true) { vm.showsHUD = hud.current != nil }
            .onChange(of: liveLine, initial: true) { vm.showsLiveLine = liveLine != nil }
            .onChange(of: vm.isOpen) { _, open in if open { clickUp.notchOpened() } }
            .onChange(of: presence.homeColumns, initial: true) { _, columns in vm.homeColumns = columns }
            // App de l'onglet affiché fermée (ou onglet demandé par une activité alors qu'elle l'est) :
            // retour à l'Accueil.
            .onChange(of: presence.isVisible(settings.tab), initial: true) { _, visible in
                if !visible { settings.tab = .home }
            }
            // Mode karaoké : les paroles se chargent aussi onglet Musique fermé.
            .onChange(of: music.track, initial: true) { if settings.karaoke { extras.refreshLyrics() } }
            .onChange(of: settings.karaoke) { if settings.karaoke { extras.refreshLyrics() } }
            .onChange(of: alerts.current?.id, initial: true) { updateAlert() }
            // Un message s'empile sur la notification affichée : même identifiant, autre contenu.
            .onChange(of: alerts.current?.stackCount) { updateAlert() }
            .onChange(of: alerts.current?.buttons.map(\.id)) { updateAlert() }
            .onChange(of: alerts.isHovered) { updateAlert() }
            .onChange(of: alerts.isEditing) { updateAlert() }
            .onChange(of: alerts.hidesContent) { updateAlert() }
            .onChange(of: VoiceNotes.shared.transcripts.count) { updateAlert() }
            .onChange(of: vm.isPrimaryScreen) { updateAlert() }
            .onChange(of: settings.notificationsOnPrimaryScreenOnly) { updateAlert() }
    }

    /// Ajoute à l'Étagère les fichiers déposés sur l'encoche.
    private func receiveDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !fileProviders.isEmpty else { return false }
        settings.tab = .shelf
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in shelf.add([url]) }
            }
        }
        return true
    }

    /// Affiche la notification en cours, sur l'écran principal seulement si c'est réglé ainsi.
    private func updateAlert() {
        let allowed = vm.isPrimaryScreen || !settings.notificationsOnPrimaryScreenOnly
        vm.showsAlert = allowed && alerts.displayed != nil
        vm.alertHasButtons = alerts.displayed?.buttons.isEmpty == false
        vm.alertExtraButtonRows = max((alerts.displayed?.buttonRows.count ?? 0) - 1, 0)
        // Texte coupé à deux lignes : le survol le déplie.
        let media = alerts.displayed?.media
        let transcript = media.flatMap { $0.kind == .voice ? VoiceNotes.shared.transcripts[$0.url] : nil }
        vm.alertExpanded = alerts.isHovered && ((transcript ?? alerts.displayed?.body)?.count ?? 0) > 80
        vm.alertMediaHeight = media?.kind == .voice ? NotchViewModel.alertVoiceHeight : 0
        // Le vocal d'une notification partie ne continue pas tout seul.
        if let playing = VoiceNotes.shared.current, playing != media?.url { VoiceNotes.shared.stop() }
        if let reply = alerts.displayed?.reply, alerts.isHovered || alerts.isEditing {
            vm.alertReplyHeight =
                NotchViewModel.alertReplyFieldHeight + (reply.suggestions.isEmpty ? 0 : NotchViewModel.alertSuggestionsHeight)
        } else {
            vm.alertReplyHeight = 0
        }
    }

    /// Une « live activity » occupe les côtés de l'encoche repliée, par priorité : Claude Code qui
    /// t'attend, caméra ou micro, téléchargement, Claude Code au travail, puis la musique.
    private var showsActivity: Bool { !activities.isEmpty }

    /// Place prise par un œil du gardien de chaque côté de l'encoche.
    private var guardianSlot: CGFloat { showsGuardianPeek ? GuardianPeek.slot : 0 }

    /// Yeux du gardien autour de l'encoche repliée, sauf quand la pince est sortie.
    private var showsGuardianPeek: Bool {
        focusGuard.isActive && !focusGuard.isClawOut && !vm.isOpen && !vm.showsAlert && !vm.showsHUD
    }

    /// Ligne en direct sous l'encoche repliée.
    private enum LiveLine { case lyrics, claude }

    /// Paroles (karaoké activé, musique en lecture, paroles synchronisées) ou action de Claude
    /// (direct activé, Claude au travail). Les deux à la fois : celle de l'activité principale.
    private var liveLine: LiveLine? {
        let lyrics = settings.karaoke && music.isPlaying && music.externalPlayer == nil && extras.hasSyncedLyrics
        let claude = settings.claudeLive && claudeCode.workingSession != nil
        switch (lyrics, claude) {
        case (true, true): return activities.first == .claudeWorking ? .claude : .lyrics
        case (true, false): return .lyrics
        case (false, true): return .claude
        case (false, false): return nil
        }
    }

    private var activities: [LiveActivity] {
        LiveActivity.active(
            settings: settings, claudeCode: claudeCode, privacy: privacy, downloads: downloads, music: music,
            calendar: calendar, timer: timer, focus: focus, calls: calls, external: external
        )
    }

    /// La bulle n'accompagne que l'encoche repliée, sans notification (elle reste avec le volume).
    /// La bulle reste à côté d'une notification : la deuxième activité ne disparaît pas.
    private var showsBubble: Bool { !vm.isOpen && !vm.isRetracted }

    @ViewBuilder
    private func activityView(_ activity: LiveActivity) -> some View {
        switch activity {
        case .claudeWaiting: CollapsedClaudeView(slotWidth: vm.activitySlotWidth)
        case .privacy:
            if meeting.callStart != nil {
                CollapsedCallTimerView(slotWidth: vm.activitySlotWidth)
            } else {
                CollapsedPrivacyView(slotWidth: vm.activitySlotWidth)
            }
        case .call: CollapsedCallView(slotWidth: vm.activitySlotWidth)
        case .meeting: CollapsedMeetingView(slotWidth: vm.activitySlotWidth)
        case .timer: CollapsedTimerView(slotWidth: vm.activitySlotWidth)
        case .focus: CollapsedFocusView(slotWidth: vm.activitySlotWidth)
        case .download: CollapsedDownloadView(slotWidth: vm.activitySlotWidth)
        case .external: CollapsedExternalView(slotWidth: vm.activitySlotWidth)
        case .claudeWorking: CollapsedClaudeWorkingView(slotWidth: vm.activitySlotWidth)
        case .music: CollapsedMusicView(slotWidth: vm.activitySlotWidth)
        }
    }

    /// Teinte du verre d'après le réglage « Liquid Glass » de macOS : couleur de fond de
    /// l'apparence courante (clair ou sombre), plus ou moins opaque.
    private var glassTint: Color {
        Color(nsColor: .windowBackgroundColor).opacity(settings.systemGlassTint * 0.85)
    }

    /// Ouverte, en style Liquid Glass. Notifications et activités restent toujours noires,
    /// comme l'encoche matérielle (effet Dynamic Island) : seule l'encoche ouverte change de style.
    private var glassActive: Bool { vm.isOpen && settings.notchStyle == .glass }

    /// Onglet Musique : la pochette en fond, à gauche, ses couleurs floutées vers la droite.
    private var showsMusicBackdrop: Bool {
        vm.isOpen && settings.tab == .music && music.hasArtworkBackdrop
    }

    /// Forme de l'encoche du Mac, en noir, sur la pochette : nette comme l'encoche physique,
    /// avec une ombre douce qui la détache de l'image.
    private var notchBand: some View {
        UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10, style: .continuous)
            .fill(.black)
            .frame(width: vm.notchSize.width, height: vm.notchSize.height)
            .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
    }

    /// Ouverte en verre noir.
    private var darkGlassActive: Bool { vm.isOpen && settings.notchStyle == .darkGlass }

    private var darkGlassGradient: LinearGradient {
        let height = vm.shapeSize(
            showsActivity: false,
            tab: settings.tab
        ).height
        let solid = min(max((vm.notchSize.height + 6) / max(height, 1), 0), 1)
        return LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: solid),
                .init(color: .black.opacity(0.35), location: min(solid + 0.14, 1)),
                .init(color: .black.opacity(0.04), location: min(solid + 0.4, 1)),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Liseré du verre : invisible contre l'encoche du Mac, il s'éclaire vers le bas.
    private var darkGlassRim: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(0), location: 0),
                .init(color: .white.opacity(0), location: 0.25),
                .init(color: .white.opacity(0.14), location: 0.7),
                .init(color: .white.opacity(0.32), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Fond selon le style choisi pour l'encoche ouverte : noir pur, verre noir (par défaut) ou
    /// Liquid Glass natif, qui suit l'apparence du Mac et son réglage de transparence.
    /// Repliée, l'encoche reste noire pour se fondre dans l'encoche physique.
    @ViewBuilder
    private func background(_ shape: NotchShape) -> some View {
        ZStack(alignment: .top) {
            shape.fill(.black)
                .opacity(glassActive || darkGlassActive ? 0 : 1)

            Color.clear
                .glassEffect(.regular.tint(glassTint), in: shape)
                .opacity(glassActive ? 1 : 0)

            // Verre noir : verre sombre sous un dégradé, noir pur sur la hauteur de l'encoche
            // du Mac (elle s'y fond), puis de plus en plus transparent vers le bas.
            // Le voile noir s'efface vite sous l'encoche pour laisser vivre le verre (flou, reflets),
            // et un fin liseré lumineux, plus marqué vers le bas, dessine le bord comme sur macOS 26.
            ZStack {
                Color.clear
                    .glassEffect(.regular.tint(.black.opacity(0.22)), in: shape)
                shape.fill(darkGlassGradient)
                // Léger reflet clair dans le bas du verre.
                shape.fill(
                    LinearGradient(
                        stops: [.init(color: .white.opacity(0), location: 0.55), .init(color: .white.opacity(0.07), location: 1)],
                        startPoint: .top, endPoint: .bottom
                    ))
                shape.stroke(darkGlassRim, lineWidth: 1.5)
            }
            .opacity(darkGlassActive ? 1 : 0)

            if showsMusicBackdrop {
                // Jusqu'au séparateur : marge du contenu, lecteur, puis la moitié de l'espacement.
                MusicBackdrop(playerWidth: 24 + vm.topRadius + MusicTab.playerWidth + MusicTab.spacing / 2)
                    .overlay(alignment: .top) {
                        if vm.hasPhysicalNotch { notchBand }
                    }
                    .clipShape(shape)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: showsMusicBackdrop)
    }
}
