import AppKit
import Carbon
import CoreAudio
import Observation
import SwiftUI

/// Commandes de visio depuis l'encoche : micro (pour toutes les apps), caméra et quitter
/// l'appel (Meet dans le navigateur, Zoom, Teams, WhatsApp).
@Observable
@MainActor
final class MeetingController {
    /// App de visio en cours, reconnue quand la caméra ou le micro est utilisé.
    enum App: Equatable {
        case meet(browser: String)
        case zoom
        case teams
        case whatsApp

        var name: String {
            switch self {
            case .meet: "Meet"
            case .zoom: "Zoom"
            case .teams: "Teams"
            case .whatsApp: "WhatsApp"
            }
        }

        /// Icône de l'app (Zoom, Teams), ou du navigateur où se trouve l'onglet Meet.
        @MainActor var icon: NSImage? {
            let ids: [String]
            switch self {
            case .meet(let browser): ids = [browser]
            case .zoom: ids = [MeetingController.zoomID]
            case .teams: ids = MeetingController.teamsIDs
            case .whatsApp: ids = [WhatsApp.bundleID]
            }
            guard let url = ids.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first
            else { return nil }
            return NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    private(set) var isMuted = false
    private(set) var app: App?

    /// Icône de la visio en cours : le favicon du site pour Meet, sinon l'icône de l'app.
    var callIcon: NSImage? {
        if case .meet = app, let favicon = Favicons.shared.image(for: "meet.google.com") { return favicon }
        return app?.icon
    }
    /// Début de l'appel en cours (caméra ou micro utilisés), pour le chrono de l'encoche.
    private(set) var callStart: Date?

    @ObservationIgnored var privacy: PrivacyMonitor?
    @ObservationIgnored var hud: HUDCenter?
    /// Début et fin d'un appel (mode visio : musique en pause, notifications discrètes).
    @ObservationIgnored var onCallStart: (@MainActor () -> Void)?
    @ObservationIgnored var onCallEnd: (@MainActor () -> Void)?
    /// Volume d'entrée à rétablir quand l'appareil ne sait pas se couper (pas de « mute »).
    @ObservationIgnored private var savedVolume: Float32?
    /// Micro coupé par Encoche : c'est lui qu'on rouvre, même si le micro par défaut a changé.
    @ObservationIgnored private var mutedDevice: AudioObjectID?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    /// Raccourci maintenu : moment de l'appui, et micro coupé à ce moment-là.
    @ObservationIgnored private var shortcutPress: (date: Date, wasMuted: Bool)?

    /// Caméra et micro libérés depuis ce délai : l'appel est terminé (évite les coupures brèves).
    static let endGrace: Duration = .seconds(5)
    /// Raccourci maintenu au moins ce temps micro coupé : « appuyer pour parler ».
    nonisolated static let pushToTalkThreshold: TimeInterval = 0.35

    static let zoomID = "us.zoom.xos"
    static let teamsIDs = ["com.microsoft.teams2", "com.microsoft.teams"]
    static let browsers = [
        "com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser",
    ]

    /// Un appel semble en cours : caméra ou micro utilisé, ou micro coupé par Encoche.
    var isInCall: Bool { callStart != nil || (privacy?.isActive ?? false) || isMuted }
    /// La caméra filme : l'app de visio la libère quand on la coupe.
    var isCameraOn: Bool { privacy?.isCameraInUse ?? false }

    /// Icône, couleur et bulle d'aide du bouton caméra.
    static func cameraButton(isOn: Bool, app: String) -> (symbol: String, help: String) {
        isOn
            ? ("video.fill", String(localized: "Couper la caméra (\(app))"))
            : ("video.slash.fill", String(localized: "Activer la caméra (\(app))"))
    }

    init() {
        isMuted = Self.inputMuted() ?? false
        var address = AudioHardware.address(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectAddPropertyListenerBlock(AudioHardware.system, &address, DispatchQueue.main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.inputDeviceChanged() }
        }
    }

    /// Casque branché ou retiré pendant l'appel : le nouveau micro reprend l'état affiché, et l'ancien
    /// ne reste pas coupé.
    private func inputDeviceChanged() {
        guard isMuted, let old = mutedDevice else {
            isMuted = Self.inputMuted() ?? false
            return
        }
        guard let new = AudioHardware.defaultDevice(.input), new != old else { return }
        setMuted(false)
        // Ancien micro débranché : il n'y a plus rien à rouvrir.
        (isMuted, mutedDevice, savedVolume) = (false, nil, nil)
        setMuted(true)
    }

    // MARK: - Micro

    /// Coupe ou réactive le micro par défaut du Mac (toutes les apps l'entendent).
    func toggleMute() { setMuted(!isMuted) }

    func setMuted(_ target: Bool, showHUD: Bool = false) {
        guard target != isMuted, let device = (target ? nil : mutedDevice) ?? AudioHardware.defaultDevice(.input) else { return }
        if Self.setMute(target, on: device) {
            isMuted = target
        } else if target {
            // Pas de « mute » sur cet appareil : on passe par le volume d'entrée.
            savedVolume = AudioHardware.get(kAudioDevicePropertyVolumeScalar, .input, on: device) ?? 1
            if AudioHardware.set(Float32(0), kAudioDevicePropertyVolumeScalar, .input, on: device) { isMuted = true }
        } else if AudioHardware.set(savedVolume ?? 1, kAudioDevicePropertyVolumeScalar, .input, on: device) {
            isMuted = false
            savedVolume = nil
        }
        mutedDevice = isMuted ? device : nil
        if showHUD { hud?.show(.microphone) }
    }

    // MARK: - Raccourci clavier

    /// Raccourci enfoncé. Micro coupé : on le rouvre tout de suite (on parle tant qu'on maintient).
    func shortcutPressed() {
        guard shortcutPress == nil else { return }
        shortcutPress = (Date(), isMuted)
        if isMuted { setMuted(false, showHUD: true) }
    }

    /// Raccourci relâché : un appui bref bascule le micro, un appui long (micro coupé au
    /// départ) le recoupe, comme un talkie-walkie.
    func shortcutReleased() {
        guard let press = shortcutPress else { return }
        shortcutPress = nil
        if press.wasMuted {
            if Self.isPushToTalk(heldFor: Date().timeIntervalSince(press.date)) { setMuted(true, showHUD: true) }
        } else {
            setMuted(true, showHUD: true)
        }
    }

    @ObservationIgnored private var hotKey: GlobalHotKey?

    /// Active ou retire le raccourci ⌃⌥M.
    func setShortcutEnabled(_ enabled: Bool) {
        hotKey?.unregister()
        hotKey = nil
        guard enabled else { return }
        hotKey = GlobalHotKey(
            keyCode: kVK_ANSI_M, modifiers: controlKey | optionKey,
            onPress: { [weak self] in self?.shortcutPressed() },
            onRelease: { [weak self] in self?.shortcutReleased() })
    }

    nonisolated static func isPushToTalk(heldFor seconds: TimeInterval) -> Bool { seconds >= pushToTalkThreshold }

    // MARK: - Début et fin d'appel

    /// Caméra ou micro ont changé : début de l'appel, ou fin après quelques secondes sans eux.
    func privacyChanged() {
        if privacy?.isActive == true {
            endTask?.cancel()
            endTask = nil
            if callStart == nil {
                callStart = Date()
                refresh()
                onCallStart?()
            } else if app == nil {
                refresh()
            }
        } else if callStart != nil, endTask == nil {
            endTask = Task { [weak self] in
                try? await Task.sleep(for: Self.endGrace)
                guard !Task.isCancelled, let self else { return }
                self.endTask = nil
                if self.privacy?.isActive != true { self.endCall() }
            }
        }
    }

    private func endCall() {
        callStart = nil
        app = nil
        // Le micro coupé depuis l'encoche ne doit pas le rester pour la suite.
        setMuted(false)
        onCallEnd?()
    }

    // MARK: - Caméra et fin d'appel

    /// Retrouve l'app de visio en cours (à l'ouverture de l'encoche pendant un appel).
    func refresh() {
        guard isInCall else { return }
        Task {
            let found = await Self.detectApp()
            if found != app { app = found }
        }
    }

    func toggleCamera() {
        guard let app else { return }
        switch app {
        case .meet(let browser):
            Task.detached { _ = Self.pressMeetButton(in: browser, labels: Self.meetCameraLabels) }
        case .zoom:
            press(key: 9, flags: [.maskCommand, .maskShift], bundleIDs: [Self.zoomID]) // ⇧⌘V
        case .teams:
            press(key: 31, flags: [.maskCommand, .maskShift], bundleIDs: Self.teamsIDs) // ⇧⌘O
        case .whatsApp:
            Task.detached { WhatsApp.pressCallButton(labels: WhatsApp.cameraLabels) }
        }
        privacy?.refreshSoon()
    }

    func leave() {
        guard let app else { return }
        switch app {
        case .meet(let browser):
            Task.detached { _ = Self.pressMeetButton(in: browser, labels: Self.meetLeaveLabels) }
        case .zoom:
            press(key: 13, flags: .maskCommand, bundleIDs: [Self.zoomID]) // ⌘W (Zoom demande confirmation)
        case .teams:
            press(key: 4, flags: [.maskCommand, .maskShift], bundleIDs: Self.teamsIDs) // ⇧⌘H
        case .whatsApp:
            Task.detached { WhatsApp.pressCallButton(labels: WhatsApp.leaveLabels) }
        }
        self.app = nil
    }

    /// Met la fenêtre de la visio au premier plan : l'onglet Meet, ou la fenêtre de réunion
    /// de Zoom ou Teams (l'app seule si la fenêtre n'est pas reconnue).
    func focusCall() {
        guard let app else {
            // App pas encore reconnue : on la cherche, puis on l'affiche.
            Task {
                guard let found = await Self.detectApp() else { return }
                if self.app == nil { self.app = found }
                self.focusCall()
            }
            return
        }
        switch app {
        case .meet(let browser):
            Task { await Self.focusMeetTab(in: browser) }
        case .zoom:
            Self.focus(bundleIDs: [Self.zoomID], windowTitles: Self.zoomWindowTitles)
        case .teams:
            Self.focus(bundleIDs: Self.teamsIDs, windowTitles: Self.teamsWindowTitles)
        case .whatsApp:
            Self.focus(bundleIDs: [WhatsApp.bundleID], windowTitles: [])
        }
    }

    /// Titres des fenêtres de réunion (français, anglais).
    nonisolated static let zoomWindowTitles = ["Réunion Zoom", "Zoom Meeting", "Zoom Webinar", "Webinaire Zoom"]
    nonisolated static let teamsWindowTitles = ["Réunion", "Meeting", "Appel", "Call"]

    /// Le titre est celui d'une fenêtre de réunion.
    nonisolated static func isCallWindow(_ title: String, titles: [String]) -> Bool {
        titles.contains { title.localizedCaseInsensitiveContains($0) }
    }

    private static func runningApp(_ bundleIDs: [String]) -> NSRunningApplication? {
        bundleIDs.lazy.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }).first
    }

    /// Fenêtre de réunion de l'app (par l'Accessibilité).
    private static func callWindow(bundleIDs: [String], titles: [String]) -> AXUIElement? {
        guard AXIsProcessTrusted(), let app = runningApp(bundleIDs) else { return nil }
        return AX.elements(AX.app(app.processIdentifier, manual: true), kAXWindowsAttribute).first {
            isCallWindow(AX.string($0, kAXTitleAttribute) ?? "", titles: titles)
        }
    }

    private static func hasCallWindow(bundleIDs: [String], titles: [String]) -> Bool {
        callWindow(bundleIDs: bundleIDs, titles: titles) != nil
    }

    private static func focus(bundleIDs: [String], windowTitles: [String]) {
        guard let app = runningApp(bundleIDs) else { return }
        if let window = callWindow(bundleIDs: bundleIDs, titles: windowTitles) {
            // Fenêtre réduite dans le Dock : on la ressort.
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        app.activate()
    }

    /// Sélectionne l'onglet Meet, ressort sa fenêtre si elle est réduite, la met devant et
    /// active le navigateur. Un onglet de réunion (avec son code) passe avant l'accueil de Meet.
    private static func focusMeetTab(in browser: String) async {
        let isSafari = browser == "com.apple.Safari"
        let select =
            isSafari
            ? "set current tab of w to t" : browser == "company.thebrowser.Browser" ? "tell t to select" : "set active tab index of w to i"
        let unminimize = isSafari ? "set miniaturized of w to false" : "set minimized of w to false"
        func pass(_ condition: String) -> String {
            """
                repeat with w in windows
                    set i to 0
                    repeat with t in tabs of w
                        set i to i + 1
                        set u to URL of t
                        if \(condition) then
                            \(select)
                            try
                                \(unminimize)
                            end try
                            set index of w to 1
                            activate
                            return "yes"
                        end if
                    end repeat
                end repeat
            """
        }
        let script = """
            tell application id "\(browser)"
            \(pass(meetCallCondition))
            \(pass("u contains \"meet.google.com/\""))
            end tell
            return "no"
            """
        if await AppleScriptRunner.run(script, cached: false)?.stringValue != "yes" {
            NSRunningApplication.runningApplications(withBundleIdentifier: browser).first?.activate()
        }
    }

    /// Onglet d'une réunion Meet (meet.google.com/abc-defg-hij), pas l'accueil.
    nonisolated static let meetCallCondition =
        "u contains \"meet.google.com/\" and u does not contain \"/landing\" and u is not \"https://meet.google.com/\""

    // MARK: - Reconnaissance de l'app

    private static func detectApp() async -> App? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        // WhatsApp ouvert en permanence ne dit rien : seul compte qu'il utilise le micro.
        if running.contains(WhatsApp.bundleID), WhatsApp.isUsingMicrophone() { return .whatsApp }
        // Zoom ou Teams simplement ouverts en arrière-plan ne doivent pas masquer une visio Meet :
        // d'abord une vraie fenêtre de réunion, puis un onglet Meet, puis l'app ouverte.
        if running.contains(zoomID), hasCallWindow(bundleIDs: [zoomID], titles: zoomWindowTitles) { return .zoom }
        if teamsIDs.contains(where: running.contains), hasCallWindow(bundleIDs: teamsIDs, titles: teamsWindowTitles) {
            return .teams
        }
        for browser in browsers where running.contains(browser) {
            if await hasMeetTab(in: browser) { return .meet(browser: browser) }
        }
        if running.contains(zoomID) { return .zoom }
        if teamsIDs.contains(where: running.contains) { return .teams }
        return nil
    }

    /// Un onglet Google Meet est ouvert dans ce navigateur.
    private static func hasMeetTab(in browser: String) async -> Bool {
        let script = """
            tell application id "\(browser)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if URL of t contains "meet.google.com/" then return "yes"
                    end repeat
                end repeat
            end tell
            return "no"
            """
        return await AppleScriptRunner.run(script, cached: true)?.stringValue == "yes"
    }

    /// Libellés des boutons de Meet (français, anglais).
    nonisolated static let meetCameraLabels = ["Désactiver la caméra", "Activer la caméra", "Turn off camera", "Turn on camera"]
    nonisolated static let meetLeaveLabels = ["Quitter l'appel", "Leave call"]

    /// Clique sur un bouton de la page Meet (par l'Accessibilité, sans changer d'onglet).
    nonisolated static func pressMeetButton(in browser: String, labels: [String]) -> Bool {
        guard AXIsProcessTrusted(),
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: browser).first?.processIdentifier
        else { return false }
        let app = AX.app(pid, manual: true)
        for window in AX.elements(app, kAXWindowsAttribute) {
            for area in AX.collect(in: window, where: { AX.role($0) == "AXWebArea" }) {
                if let button = AX.first(
                    in: area, maxDepth: 40,
                    where: { element in
                        AX.role(element) == "AXButton" && matchesMeetButton(AX.label(of: element), labels: labels)
                    })
                {
                    return AX.press(button)
                }
            }
        }
        return false
    }

    /// Le libellé d'un bouton Meet commence par l'un des libellés (« Désactiver la caméra (⌘ + E) »).
    nonisolated static func matchesMeetButton(_ label: String, labels: [String]) -> Bool {
        let normalized = label.replacingOccurrences(of: "’", with: "'")
        return labels.contains { normalized.hasPrefix($0) }
    }

    private func press(key: CGKeyCode, flags: CGEventFlags, bundleIDs: [String]) {
        guard let app = bundleIDs.lazy.compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }).first
        else { return }
        AX.press(key: key, flags: flags, to: app.processIdentifier)
    }

    // MARK: - CoreAudio

    private static func inputMuted() -> Bool? {
        AudioHardware.defaultDevice(.input).flatMap { AudioHardware.flag(kAudioDevicePropertyMute, .input, on: $0) }
    }

    private static func setMute(_ muted: Bool, on device: AudioDeviceID) -> Bool {
        AudioHardware.isSettable(kAudioDevicePropertyMute, .input, on: device)
            && AudioHardware.set(UInt32(muted ? 1 : 0), kAudioDevicePropertyMute, .input, on: device)
    }
}

/// Commandes d'appel en haut à gauche de l'encoche ouverte : micro, caméra, quitter.
struct MeetingControls: View {
    @Environment(MeetingController.self) private var meeting
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if meeting.isInCall {
            HStack(spacing: 4) {
                MeetingButton(
                    symbol: meeting.isMuted ? "mic.slash.fill" : "mic.fill",
                    tint: meeting.isMuted ? .red : .primary,
                    filled: meeting.isMuted,
                    showsLevel: !meeting.isMuted && settings.micLevelMeter,
                    help: meeting.isMuted ? String(localized: "Réactiver le micro") : String(localized: "Couper le micro")
                ) { meeting.toggleMute() }
                // Retrouver la visio : l'onglet Meet, ou la fenêtre de Zoom ou Teams.
                MeetingButton(
                    symbol: "macwindow.on.rectangle", icon: meeting.callIcon, tint: .primary, filled: false,
                    help: meeting.app.map { app in
                        if case .meet = app { return String(localized: "Afficher l'onglet Meet") }
                        return String(localized: "Afficher la fenêtre \(app.name)")
                    } ?? String(localized: "Retrouver la visio")
                ) { meeting.focusCall() }
                if let app = meeting.app {
                    let camera = MeetingController.cameraButton(isOn: meeting.isCameraOn, app: app.name)
                    MeetingButton(
                        symbol: camera.symbol, tint: meeting.isCameraOn ? .primary : .red, filled: !meeting.isCameraOn,
                        help: camera.help
                    ) { meeting.toggleCamera() }
                    MeetingButton(
                        symbol: "phone.down.fill", tint: .red, filled: true,
                        help: String(localized: "Quitter l'appel (\(app.name))")
                    ) {
                        meeting.leave()
                    }
                }
            }
            .onAppear { meeting.refresh() }
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
}

private struct MeetingButton: View {
    let symbol: String
    /// Icône d'app à la place du symbole (ex. Safari pour l'onglet Meet).
    var icon: NSImage? = nil
    let tint: Color
    let filled: Bool
    /// Vu-mètre du micro à côté de l'icône.
    var showsLevel = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(filled ? Color.white : tint)
                }
                if showsLevel {
                    MicLevelBars()
                }
            }
            .frame(width: showsLevel ? 38 : 26, height: 22)
            .glassButton(in: Capsule(), tint: filled ? tint : nil)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Indicateur du raccourci micro : micro coupé en rouge, ouvert en vert.
struct MicrophoneHUDView: View {
    @Environment(MeetingController.self) private var meeting

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: meeting.isMuted ? "mic.slash.fill" : "mic.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(meeting.isMuted ? .red : .green)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 18)
            Text(meeting.isMuted ? String(localized: "Micro coupé") : String(localized: "Micro ouvert"))
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let app = meeting.app {
                Text(app.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .foregroundStyle(.white)
    }
}

/// Visio en cours dans l'encoche repliée : l'app (ou le micro coupé, en rouge) à gauche,
/// la durée de l'appel à droite. Un clic sur la gauche coupe ou réactive le micro.
struct CollapsedCallTimerView: View {
    @Environment(MeetingController.self) private var meeting
    @Environment(AppSettings.self) private var settings
    @Environment(PrivacyMonitor.self) private var privacy
    let slotWidth: CGFloat

    var body: some View {
        let indicator = PrivacyIndicator(privacy: privacy, meeting: meeting)
        TimelineView(.periodic(from: .now, by: 1)) { context in
            CollapsedActivityLayout(slotWidth: slotWidth) {
                leading(indicator)
            } trailing: {
                Text(meeting.callStart.map { Clock.text(Int(context.date.timeIntervalSince($0))) } ?? "")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(meeting.isMuted ? .red : indicator.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.trailing, 4)
            }
        }
        .help(help)
    }

    @ViewBuilder
    private func leading(_ indicator: PrivacyIndicator) -> some View {
        if meeting.isMuted {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.red)
                .transition(.scale.combined(with: .opacity))
        } else if let icon = meeting.callIcon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 16, height: 16)
                .background {
                    // On parle : un halo vert qui suit la voix.
                    if settings.micLevelMeter { MicLevelHalo() }
                }
                .transition(.scale.combined(with: .opacity))
        } else {
            Image(systemName: indicator.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(indicator.color)
        }
    }

    private var help: String {
        let mute =
            meeting.isMuted
            ? String(localized: "Clic à gauche : réactiver le micro") : String(localized: "Clic à gauche : couper le micro")
        return [meeting.app?.name, mute, String(localized: "clic à droite : afficher la visio")].compactMap { $0 }.joined(separator: " · ")
    }
}
