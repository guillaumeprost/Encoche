import AppKit

/// Détecte les écrans sur lesquels une app est en plein écran.
///
/// macOS affiche nos fenêtres (niveau barre de menus) même sur les bureaux plein écran,
/// donc on le détecte nous-mêmes : en plein écran, une fenêtre normale (niveau 0)
/// couvre tout l'écran, barre de menus comprise — ce qu'une fenêtre simplement
/// agrandie ne fait jamais. Les bornes des fenêtres sont lisibles sans permission.
///
/// Sur un écran à encoche, une app plein écran (vidéo de Safari…) s'arrête sous l'encoche :
/// elle a alors les mêmes bornes qu'une fenêtre agrandie. On regarde donc aussi le type du
/// bureau affiché sur chaque écran (bureau plein écran ou non), lu via SkyLight (privé).
@MainActor
final class FullScreenDetector {
    private let onChange: (Set<CGDirectDisplayID>) -> Void
    private var current: Set<CGDirectDisplayID> = []
    private var timer: Timer?

    init(onChange: @escaping (Set<CGDirectDisplayID>) -> Void) {
        self.onChange = onChange

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkSoon() }
            }
        }
        // Filet de sécurité : entrée en plein écran sans changement d'app active, etc.
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    /// Vérifie tout de suite, puis après l'animation de passage en plein écran.
    private func checkSoon() {
        check()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            self?.check()
        }
    }

    func check() {
        let detected = Self.fullScreenDisplays()
        guard detected != current else { return }
        current = detected
        onChange(detected)
    }

    private static func fullScreenDisplays() -> Set<CGDirectDisplayID> {
        guard
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
            ) as? [[String: Any]]
        else { return [] }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let covering: [CGRect] = windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                window[kCGWindowOwnerPID as String] as? pid_t != ownPID,
                let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return nil }
            return bounds
        }

        var screens: [CGDirectDisplayID: CGRect] = [:]
        var uuids: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            screens[id] = screen.quartzFrame
            if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
                uuids[id] = CFUUIDCreateString(nil, uuid) as String
            }
        }
        return ScreenLayout.coveredDisplays(screens: screens, windows: covering)
            .union(ScreenLayout.fullScreenSpaceDisplays(currentSpaceTypes: Spaces.currentTypes(), displayUUIDs: uuids))
    }
}

/// Bureaux (Spaces) affichés sur chaque écran, lus via SkyLight (privé). Si une mise à jour
/// de macOS change cette fonction, on ne lit rien et seule la détection par les bornes reste.
@MainActor
private enum Spaces {
    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let functions: (connection: Int32, copy: CopyManagedDisplaySpaces)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
            let mainConnection = dlsym(handle, "SLSMainConnectionID"),
            let copy = dlsym(handle, "SLSCopyManagedDisplaySpaces")
        else { return nil }
        return (
            unsafeBitCast(mainConnection, to: MainConnectionID.self)(),
            unsafeBitCast(copy, to: CopyManagedDisplaySpaces.self)
        )
    }()

    /// Type du bureau affiché, par identifiant d'écran (UUID, ou « Main » quand les écrans
    /// partagent leurs bureaux).
    static func currentTypes() -> [String: Int] {
        guard let functions, let displays = functions.copy(functions.connection)?.takeRetainedValue() as? [[String: Any]]
        else { return [:] }
        var types: [String: Int] = [:]
        for display in displays {
            guard let id = display["Display Identifier"] as? String,
                let current = display["Current Space"] as? [String: Any],
                let type = current["type"] as? Int
            else { continue }
            types[id] = type
        }
        return types
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// Cadre de l'écran en coordonnées Quartz (origine en haut à gauche de l'écran principal),
    /// celles qu'utilise CGWindowList.
    var quartzFrame: CGRect {
        ScreenLayout.quartzFrame(frame, primaryHeight: NSScreen.screens.first?.frame.height ?? frame.height)
    }
}
