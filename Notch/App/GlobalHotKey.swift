import Carbon

/// Raccourci clavier valable dans toutes les apps (API Carbon : aucune permission requise).
/// Prévient à l'appui et au relâchement, pour les raccourcis qu'on maintient.
@MainActor
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    private let onPress: @MainActor () -> Void
    private let onRelease: @MainActor () -> Void

    private static var nextID: UInt32 = 1
    private static var registered: [UInt32: GlobalHotKey] = [:]
    private static var handlerInstalled = false
    /// « ENCH » : signature des raccourcis d'Encoche.
    private static let signature: OSType = 0x454E_4348

    /// `keyCode` : touche virtuelle (`kVK_…`) ; `modifiers` : `cmdKey`, `optionKey`, `controlKey`, `shiftKey`.
    init?(keyCode: Int, modifiers: Int, onPress: @escaping @MainActor () -> Void, onRelease: @escaping @MainActor () -> Void) {
        id = Self.nextID
        Self.nextID += 1
        self.onPress = onPress
        self.onRelease = onRelease
        Self.installHandler()
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var ref: EventHotKeyRef?
        guard
            RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetEventDispatcherTarget(), 0, &ref) == noErr
        else { return nil }
        self.ref = ref
        Self.registered[id] = self
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.registered[id] = nil
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr, hotKeyID.signature == GlobalHotKey.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let id = hotKeyID.id
                // Les événements Carbon arrivent sur le fil principal.
                MainActor.assumeIsolated {
                    guard let hotKey = GlobalHotKey.registered[id] else { return }
                    if pressed { hotKey.onPress() } else { hotKey.onRelease() }
                }
                return noErr
            }, types.count, &types, nil, nil)
    }
}
