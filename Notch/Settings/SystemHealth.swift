import AppKit
import Observation

/// Diagnostic des mécanismes non documentés de macOS dont dépend Encoche (bases internes,
/// fonctions privées du serveur de fenêtres…). Une mise à jour de macOS peut les casser :
/// au lieu d'échouer en silence, Encoche le montre dans ses réglages et prévient une fois
/// quand un mécanisme qui marchait cesse de répondre.
@Observable
@MainActor
final class SystemHealth {
    struct Check: Identifiable, Equatable {
        enum Status: Equatable {
            case ok
            /// Une autorisation manque : rien de cassé, c'est à régler.
            case needsPermission(String)
            /// Le mécanisme ne répond plus (symbole ou fichier introuvable).
            case broken
        }

        let id: String
        let title: String
        /// Ce qui ne marche plus s'il est cassé.
        let impact: String
        let status: Status
    }

    private(set) var checks: [Check] = []

    @ObservationIgnored var alerts: AlertCenter?
    @ObservationIgnored var openSettings: @MainActor () -> Void = {}
    @ObservationIgnored var notificationAccess: () -> SystemNotificationWatcher.Access = { .granted }

    private static let healthyKey = "systemHealth.healthy"

    /// Relit l'état de chaque mécanisme.
    func run() {
        checks = Self.probes(notificationAccess: notificationAccess())
    }

    /// Au lancement : prévient des mécanismes qui marchaient et ne répondent plus.
    func runAtLaunch(defaults: UserDefaults = .standard) {
        run()
        let wasHealthy = Set(defaults.stringArray(forKey: Self.healthyKey) ?? [])
        let newlyBroken = Self.newlyBroken(checks, wasHealthy: wasHealthy)
        defaults.set(checks.filter { $0.status == .ok }.map(\.id), forKey: Self.healthyKey)
        guard !newlyBroken.isEmpty else { return }
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        let impacts = newlyBroken.map(\.impact).joined(separator: " ; ")
        alerts?.post(
            NotchAlert(
                icon: .symbol("stethoscope", .orange),
                source: "Encoche",
                title: newlyBroken.count == 1
                    ? String(localized: "\(newlyBroken[0].title) ne répond plus")
                    : String(localized: "\(newlyBroken.count) fonctions ne répondent plus"),
                body: String(localized: "macOS \(version) a changé un mécanisme interne : \(impacts). Détails dans les réglages."),
                action: .run { [openSettings] in openSettings() }
            ))
    }

    /// Mécanismes sains au lancement précédent qui ne le sont plus (cassés, pas une autorisation retirée).
    nonisolated static func newlyBroken(_ checks: [Check], wasHealthy: Set<String>) -> [Check] {
        checks.filter { $0.status == .broken && wasHealthy.contains($0.id) }
    }

    // MARK: - Sondes

    private static func probes(notificationAccess: SystemNotificationWatcher.Access) -> [Check] {
        let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
        var list: [Check] = []

        let notifications: Check.Status =
            switch notificationAccess {
            case .granted: .ok
            case .denied: .needsPermission(String(localized: "Accès complet au disque"))
            case .unavailable: .broken
            }
        list.append(
            Check(
                id: "notificationsDB", title: String(localized: "Base des notifications"),
                impact: String(localized: "les notifications passent par les bannières (moins fiables)"), status: notifications))

        list.append(
            Check(
                id: "banners", title: String(localized: "Lecture des bannières"),
                impact: String(localized: "les bannières de macOS restent affichées"),
                status: AXIsProcessTrusted() ? .ok : .needsPermission(String(localized: "Accessibilité"))))

        let focusDB = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json").path
        let focus: Check.Status =
            FileManager.default.isReadableFile(atPath: focusDB)
            ? .ok
            : FileManager.default.fileExists(atPath: (focusDB as NSString).deletingLastPathComponent)
                ? .needsPermission(String(localized: "Accès complet au disque")) : .broken
        list.append(
            Check(
                id: "focus", title: String(localized: "Mode Concentration"),
                impact: String(localized: "le mode Concentration n'est plus suivi"), status: focus))

        list.append(
            Check(
                id: "lockScreen", title: String(localized: "Écran de verrouillage"),
                impact: String(localized: "l'encoche ne s'affiche plus sur l'écran verrouillé"),
                status: symbols(
                    in: skyLight,
                    [
                        "SLSMainConnectionID", "SLSSpaceCreate", "SLSSpaceSetAbsoluteLevel", "SLSShowSpaces",
                        "SLSSpaceAddWindowsAndRemoveFromSpaces",
                    ])))
        list.append(
            Check(
                id: "fullScreen", title: String(localized: "Plein écran"),
                impact: String(localized: "l'encoche reste visible sur les vidéos en plein écran"),
                status: symbols(in: skyLight, ["SLSCopyManagedDisplaySpaces"])))
        list.append(
            Check(
                id: "screenShare", title: String(localized: "Partage d'écran"),
                impact: String(localized: "les notifications ne sont plus masquées pendant un partage d'écran"),
                status: symbols(in: skyLight, ["SLSIsScreenWatcherPresent"])))
        list.append(
            Check(
                id: "brightness", title: String(localized: "Luminosité"), impact: String(localized: "l'indicateur de luminosité disparaît"),
                status: symbols(
                    in: "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                    ["DisplayServicesGetBrightness", "DisplayServicesSetBrightness"])))
        list.append(
            Check(
                id: "remoteAX", title: String(localized: "Contrôle des visios"),
                impact: String(localized: "couper le micro ou la caméra d'une visio dans le navigateur ne marche plus"),
                status: dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementCreateWithRemoteToken") != nil ? .ok : .broken))

        let adapterOK =
            Bundle.main.path(forResource: "mediaremote-adapter", ofType: "pl") != nil
            && FileManager.default.isExecutableFile(atPath: "/usr/bin/perl")
            && dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) != nil
        list.append(
            Check(
                id: "nowPlaying", title: String(localized: "Autres lecteurs (YouTube, Deezer…)"),
                impact: String(localized: "seules Musique et Spotify s'affichent"), status: adapterOK ? .ok : .broken))
        return list
    }

    private static func symbols(in path: String, _ names: [String]) -> Check.Status {
        guard let handle = dlopen(path, RTLD_LAZY) else { return .broken }
        return names.allSatisfy { dlsym(handle, $0) != nil } ? .ok : .broken
    }
}
