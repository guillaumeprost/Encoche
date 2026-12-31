import CoreAudio
import Foundation
import IOBluetooth
import Observation

/// Connexion et déconnexion des appareils Bluetooth (AirPods, casque, clavier…),
/// annoncées sous l'encoche avec la batterie de l'appareil quand macOS la connaît.
///
/// Deux sources : IOBluetooth pour les claviers, souris et casques classiques, et les
/// appareils audio de CoreAudio pour les AirPods, que la bascule automatique entre
/// appareils Apple ne signale plus à IOBluetooth.
@Observable
@MainActor
final class BluetoothMonitor: NSObject {
    struct Event: Equatable {
        let address: String
        let name: String
        let symbol: String
        let isConnected: Bool
        var battery: BatteryLevels?
        /// Annonce de batterie faible (et non de connexion).
        var isLowBattery = false
    }

    /// Batterie d'un appareil : écouteurs gauche et droit et boîtier pour les AirPods,
    /// sinon la batterie principale.
    struct BatteryLevels: Equatable {
        var left: Int?
        var right: Int?
        var `case`: Int?
        var main: Int?

        /// Le plus faible des écouteurs, sinon la batterie principale.
        var lowest: Int? { [left, right].compactMap { $0 }.min() ?? main }
        var hasBuds: Bool { left != nil || right != nil }
    }

    /// Casque ou écouteurs Bluetooth connectés en ce moment, pour l'encoche ouverte.
    struct Accessory: Identifiable, Equatable {
        let name: String
        let address: String?
        let symbol: String
        var battery: BatteryLevels?
        var id: String { address ?? name }
    }

    private(set) var lastEvent: Event?
    private(set) var accessories: [Accessory] = []
    /// Appareils dont on a cliqué l'icône dans l'encoche ouverte pour voir la batterie.
    private(set) var revealedBattery: Set<String> = []

    /// Clic sur l'icône d'un casque : affiche sa batterie (relue au plus toutes les 30 s), ou la masque.
    func toggleBattery(of accessory: Accessory) {
        if revealedBattery.remove(accessory.id) == nil {
            revealedBattery.insert(accessory.id)
            Task { await refreshBatteries() }
        }
    }

    /// Encoche refermée : les icônes repartent sans batterie.
    func hideBatteries() { revealedBattery = [] }

    /// Seuils de batterie faible annoncés, du plus haut au plus bas.
    nonisolated static let lowBatteryThresholds = [20, 10]

    @ObservationIgnored var hud: HUDCenter?
    @ObservationIgnored var isEnabled: () -> Bool = { true }
    @ObservationIgnored var lowBatteryAlertsEnabled: () -> Bool = { true }
    /// Dernier seuil de batterie faible annoncé, par appareil.
    @ObservationIgnored private var alertedThreshold: [String: Int] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var quickRetries = 0
    private static let maxQuickRetries = 8
    @ObservationIgnored private var lastBatteryRead: Date?
    @ObservationIgnored private var connectNotification: IOBluetoothUserNotification?
    @ObservationIgnored private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    /// À l'abonnement, macOS annonce les appareils déjà connectés : on les ignore.
    @ObservationIgnored private let startDate = Date()
    /// Appareils audio Bluetooth (AirPods…) actuellement présents, par nom.
    @ObservationIgnored private var audioAccessories: [String: String?] = [:]

    func start() {
        guard connectNotification == nil else { return }
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        )
        audioAccessories = Self.bluetoothAudioDevices()
        syncAccessories()
        var address = AudioHardware.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioHardware.system, &address, DispatchQueue.main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.audioDevicesChanged() }
        }
    }

    /// Appareils Apple qui se reconnectent sans cesse en arrière-plan (Continuité) : pas
    /// d'annonce, ce ne sont pas des accessoires que l'on branche.
    nonisolated static func isBackgroundDevice(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["watch", "iphone", "ipad"].contains { name.contains($0) }
    }

    // MARK: - Appareils audio (AirPods)

    private func audioDevicesChanged() {
        let current = Self.bluetoothAudioDevices()
        for (name, address) in current where audioAccessories[name] == nil {
            announce(name: name, address: address, symbol: Self.symbol(forName: name, isAudio: true), connected: true)
            if let address { Task { await self.loadBattery(address: address) } }
        }
        for (name, address) in audioAccessories where current[name] == nil {
            announce(name: name, address: address, symbol: Self.symbol(forName: name, isAudio: true), connected: false)
            alertedThreshold[address.map(Self.normalized) ?? name] = nil
        }
        audioAccessories = current
        syncAccessories()
    }

    /// Recopie les appareils audio présents dans `accessories`, en gardant les batteries connues,
    /// et relève la batterie régulièrement tant qu'il y en a.
    private func syncAccessories() {
        let known = Dictionary(accessories.map { ($0.id, $0.battery) }, uniquingKeysWith: { first, _ in first })
        accessories =
            audioAccessories
            .compactMap { name, address -> Accessory? in
                let address = address.map(Self.normalized)
                // CoreAudio garde parfois l'appareil un instant après la déconnexion.
                if let address, let device = IOBluetoothDevice(addressString: address), !device.isConnected() {
                    return nil
                }
                return Accessory(
                    name: name, address: address, symbol: Self.symbol(forName: name, isAudio: true),
                    battery: known[address ?? name] ?? nil)
            }
            .sorted { $0.name < $1.name }
        if accessories.contains(where: { !known.keys.contains($0.id) }) { quickRetries = 0 }
        if accessories.isEmpty {
            pollTask?.cancel()
            pollTask = nil
        } else if pollTask == nil {
            pollTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                while !Task.isCancelled, let self {
                    self.syncAccessories()
                    await self.refreshBatteries(force: true)
                    // macOS ne connaît pas toujours la batterie juste après la connexion :
                    // on réessaie vite tant qu'elle manque, puis toutes les 5 minutes.
                    // Certains appareils ne la donnent jamais : pas plus de quelques essais.
                    let retries = self.quickRetries < Self.maxQuickRetries && self.accessories.contains { $0.battery == nil }
                    if retries { self.quickRetries += 1 }
                    try? await Task.sleep(for: .seconds(retries ? 15 : 5 * 60))
                }
            }
        }
    }

    /// Relit la batterie des casques connectés (au plus toutes les 30 s), et prévient
    /// quand un écouteur passe sous 20 % puis 10 %.
    func refreshBatteries(force: Bool = false) async {
        guard !accessories.isEmpty else { return }
        if !force, let lastBatteryRead, Date().timeIntervalSince(lastBatteryRead) < 30 { return }
        lastBatteryRead = Date()
        guard let output = await ProcessRunner.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"])
        else { return }
        for index in accessories.indices {
            guard let address = accessories[index].address,
                let levels = Self.parseBattery(output.data, address: address)
            else { continue }
            accessories[index].battery = levels
            checkLowBattery(accessories[index], levels: levels)
        }
    }

    private func checkLowBattery(_ accessory: Accessory, levels: BatteryLevels) {
        guard let lowest = levels.lowest else { return }
        let previous = alertedThreshold[accessory.id]
        guard let threshold = Self.lowBatteryThreshold(level: lowest, alreadyAlerted: previous) else {
            // Rechargé au-dessus du dernier seuil annoncé : on pourra prévenir à nouveau.
            if let previous, lowest > previous { alertedThreshold[accessory.id] = nil }
            return
        }
        alertedThreshold[accessory.id] = threshold
        guard lowBatteryAlertsEnabled() else { return }
        lastAnnounce = Date()
        lastEvent = Event(
            address: accessory.id, name: accessory.name, symbol: accessory.symbol, isConnected: true,
            battery: levels, isLowBattery: true)
        hud?.show(.device, for: .seconds(4))
    }

    /// Seuil à annoncer pour ce niveau, s'il est plus bas que le dernier annoncé.
    nonisolated static func lowBatteryThreshold(level: Int, alreadyAlerted: Int?) -> Int? {
        guard let threshold = lowBatteryThresholds.last(where: { level <= $0 }) else { return nil }
        if let alreadyAlerted, threshold >= alreadyAlerted { return nil }
        return threshold
    }

    /// Appareils audio Bluetooth par nom, avec leur adresse lue dans leur identifiant
    /// (« 1C-77-54-6F-6B-3C:output ») ; entrée et sortie d'un même appareil ne comptent qu'une fois.
    private static func bluetoothAudioDevices() -> [String: String?] {
        var result: [String: String?] = [:]
        for device in AudioHardware.devices() {
            let transport: UInt32? = AudioHardware.get(kAudioDevicePropertyTransportType, on: device)
            guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                let name = AudioHardware.string(kAudioObjectPropertyName, on: device)
            else { continue }
            let address = AudioHardware.string(kAudioDevicePropertyDeviceUID, on: device).flatMap(Self.address(inUID:))
            result[name] = result[name] ?? address
        }
        return result
    }

    /// Adresse Bluetooth au début de l'identifiant CoreAudio d'un appareil.
    nonisolated static func address(inUID uid: String) -> String? {
        guard let match = uid.firstMatch(of: /^([0-9A-Fa-f]{2}[-:]){5}[0-9A-Fa-f]{2}/) else { return nil }
        return normalized(String(match.0))
    }

    // IOBluetooth appelle ces méthodes depuis la file de CoreBluetooth, pas toujours depuis
    // le thread principal : on y revient avant de toucher à l'état (sinon Swift arrête l'app).
    @objc private nonisolated func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let device = device
        onMain { $0.handleConnection(of: device) }
    }

    @objc private nonisolated func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        nonisolated(unsafe) let notification = notification
        nonisolated(unsafe) let device = device
        onMain { $0.handleDisconnection(of: device, notification: notification) }
    }

    private nonisolated func onMain(_ work: @escaping @MainActor (BluetoothMonitor) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work(self) }
        } else {
            DispatchQueue.main.async { work(self) }
        }
    }

    private func handleConnection(of device: IOBluetoothDevice) {
        guard let address = device.addressString, !Self.isBackgroundDevice(device.name ?? "") else { return }
        disconnectNotifications[address]?.unregister()
        disconnectNotifications[address] = device.register(
            forDisconnectNotification: self,
            selector: #selector(deviceDisconnected(_:device:))
        )
        guard Date().timeIntervalSince(startDate) > 3 else { return }
        announce(device, connected: true)
        syncAccessories()
        Task { await self.loadBattery(address: address) }
    }

    private func handleDisconnection(of device: IOBluetoothDevice, notification: IOBluetoothUserNotification) {
        notification.unregister()
        if let address = device.addressString { disconnectNotifications[address] = nil }
        announce(device, connected: false)
        syncAccessories()
    }

    private func announce(_ device: IOBluetoothDevice, connected: Bool) {
        let name = device.name ?? String(localized: "Appareil Bluetooth")
        let isAudio = device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorAudio)
        let symbol =
            device.deviceClassMajor == UInt32(kBluetoothDeviceClassMajorPeripheral)
                && Self.symbol(forName: name, isAudio: false) == Self.genericSymbol
            ? "keyboard" : Self.symbol(forName: name, isAudio: isAudio)
        announce(name: name, address: device.addressString.map(Self.normalized), symbol: symbol, connected: connected)
    }

    private func announce(name: String, address: String?, symbol: String, connected: Bool) {
        guard isEnabled() else { return }
        let id = address ?? name
        // Les deux sources peuvent signaler le même appareil : une seule annonce.
        if let lastEvent, !lastEvent.isLowBattery, lastEvent.address == id || lastEvent.name == name, lastEvent.isConnected == connected,
            let lastAnnounce, Date().timeIntervalSince(lastAnnounce) < 10
        {
            return
        }
        lastAnnounce = Date()
        lastEvent = Event(address: id, name: name, symbol: symbol, isConnected: connected, battery: nil)
        hud?.show(.device, for: .seconds(connected ? 3.5 : 2.5))
    }

    @ObservationIgnored private var lastAnnounce: Date?

    /// La batterie des AirPods n'a pas d'API publique : on la lit dans le rapport système,
    /// qui la donne quelques secondes après la connexion.
    private func loadBattery(address: String) async {
        for delay in [1.5, 3.0] {
            try? await Task.sleep(for: .seconds(delay))
            guard let event = lastEvent, Self.normalized(event.address) == Self.normalized(address), event.isConnected
            else { return }
            if let levels = await Self.batteryLevels(address: address) {
                lastEvent?.battery = levels
                if let index = accessories.firstIndex(where: { $0.address == Self.normalized(address) }) {
                    accessories[index].battery = levels
                }
                hud?.show(.device, for: .seconds(levels.hasBuds ? 4 : 3))
                return
            }
        }
    }

    private nonisolated static func batteryLevels(address: String) async -> BatteryLevels? {
        guard let output = await ProcessRunner.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]) else { return nil }
        return parseBattery(output.data, address: address)
    }

    /// `SPBluetoothDataType[0].device_connected` : `[{ "Nom": { "device_address": …, "device_batteryLevelLeft": "80%" … } }]`.
    nonisolated static func parseBattery(_ data: Data, address: String) -> BatteryLevels? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let controllers = root["SPBluetoothDataType"] as? [[String: Any]]
        else { return nil }
        let wanted = normalized(address)
        for controller in controllers {
            for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
                for case let info as [String: Any] in entry.values {
                    guard normalized(info["device_address"] as? String ?? "") == wanted else { continue }
                    let levels = BatteryLevels(
                        left: percent(info["device_batteryLevelLeft"]),
                        right: percent(info["device_batteryLevelRight"]),
                        case: percent(info["device_batteryLevelCase"]),
                        main: percent(info["device_batteryLevelMain"]) ?? percent(info["device_batteryLevel"]))
                    return levels.lowest == nil && levels.case == nil ? nil : levels
                }
            }
        }
        return nil
    }

    private nonisolated static func percent(_ value: Any?) -> Int? {
        (value as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) }
    }

    private nonisolated static func normalized(_ address: String) -> String {
        address.uppercased().replacingOccurrences(of: "-", with: ":")
    }

    private static let genericSymbol = "dot.radiowaves.left.and.right"

    private static func symbol(forName name: String, isAudio: Bool) -> String {
        let name = name.lowercased()
        if name.contains("airpods max") { return "airpods.max" }
        if name.contains("airpods pro") { return "airpods.pro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("beats") { return "beats.headphones" }
        if name.contains("keyboard") || name.contains("clavier") { return "keyboard" }
        if name.contains("mouse") || name.contains("souris") { return "magicmouse" }
        if name.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if name.contains("iphone") { return "iphone" }
        if name.contains("controller") || name.contains("manette") { return "gamecontroller.fill" }
        // Casques, enceintes.
        if isAudio { return "headphones" }
        return genericSymbol
    }
}
