import AppKit
import Foundation
import Observation
import SystemConfiguration

/// VPN de ce Mac, pour l'encart de l'encoche ouverte : ceux qui sont connectés, et un
/// interrupteur pour chacun.
///
/// Deux sources : les services VPN des réglages Réseau (IKEv2, L2TP, et les VPN des apps
/// comme WireGuard, Tailscale ou Cloudflare WARP), dont macOS donne l'état et qu'il sait
/// connecter ou déconnecter ; puis, en secours, les tunnels montés hors des réglages
/// (OpenVPN, Tunnelblick…), repérés à leur interface `utun`/`tun`/`ppp` qui porte une
/// adresse IPv4 — affichés, mais pas commandables. Les tunnels du système (Relais privé
/// iCloud, Continuité) n'ont pas d'adresse IPv4.
@Observable
@MainActor
final class VPNMonitor {
    enum Status: Equatable {
        case disconnected, connecting, connected, disconnecting

        init(_ status: SCNetworkConnectionStatus) {
            switch status {
            case .connected: self = .connected
            case .connecting: self = .connecting
            case .disconnecting: self = .disconnecting
            default: self = .disconnected
            }
        }

        var isTransitioning: Bool { self == .connecting || self == .disconnecting }
    }

    struct VPN: Identifiable, Equatable {
        /// Identifiant du service dans les réglages Réseau, ou nom de l'interface.
        let id: String
        let name: String
        var status: Status
        let interface: String?
        let address: String?
        /// Service des réglages Réseau : macOS sait le connecter et le déconnecter.
        let isControllable: Bool
        /// App qui a monté le tunnel, pour un VPN hors des réglages : on l'ouvre pour le couper.
        var appBundleID: String? = nil
    }

    /// Apps qui montent leur tunnel hors des réglages Réseau, sans commande pour le piloter.
    nonisolated static let tunnelApps: [(bundleID: String, name: String)] = [
        ("org.openvpn.client.app", "OpenVPN Connect"),
        ("net.tunnelblick.tunnelblick", "Tunnelblick"),
        ("com.sparklabs.Viscosity", "Viscosity"),
    ]

    /// Ouvre le panneau VPN de Réglages Système. Lancé à froid, Réglages Système ignore le
    /// panneau demandé et s'ouvre sur Réseau : on redemande le panneau une fois qu'il est lancé.
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension")
        else { return }
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty
        NSWorkspace.shared.open(url)
        guard !wasRunning else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            NSWorkspace.shared.open(url)
        }
    }

    /// Ouvre l'app d'un VPN qu'Encoche ne sait pas commander.
    func openApp(of vpn: VPN) {
        guard let bundleID = vpn.appBundleID,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Tous les VPN connus, connectés ou non.
    private(set) var vpns: [VPN] = []
    /// Ceux qui sont connectés (ou en train de changer d'état).
    var connections: [VPN] { vpns.filter { $0.status != .disconnected } }

    @ObservationIgnored private var store: SCDynamicStore?
    @ObservationIgnored private var followTask: Task<Void, Never>?

    func start() {
        guard store == nil else { return }
        var context = SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            let monitor = Unmanaged<VPNMonitor>.fromOpaque(info).takeUnretainedValue()
            // La source est posée sur la boucle principale.
            MainActor.assumeIsolated { monitor.refresh() }
        }
        guard let store = SCDynamicStoreCreate(nil, "Encoche.VPN" as CFString, callback, &context) else { return }
        let patterns = [
            "State:/Network/Service/.*/(IPv4|PPP|IPSec|VPN)",
            "State:/Network/Interface/.*/IPv4",
            "Setup:/Network/Service/.*",
        ]
        SCDynamicStoreSetNotificationKeys(store, nil, patterns as CFArray)
        if let source = SCDynamicStoreCreateRunLoopSource(nil, store, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        self.store = store
        refresh()
    }

    /// Connecte ou déconnecte un VPN des réglages Réseau.
    func setConnected(_ connected: Bool, _ vpn: VPN) {
        guard vpn.isControllable,
            let connection = SCNetworkConnectionCreateWithServiceID(nil, vpn.id as CFString, nil, nil)
        else { return }
        // `linger` : le VPN reste connecté si Encoche quitte.
        let accepted = connected ? SCNetworkConnectionStart(connection, nil, true) : SCNetworkConnectionStop(connection, true)
        guard accepted, let index = vpns.firstIndex(where: { $0.id == vpn.id }) else { return }
        vpns[index].status = connected ? .connecting : .disconnecting
        follow()
    }

    /// Pendant la connexion, macOS ne publie pas toujours de changement : on relit l'état
    /// chaque demi-seconde jusqu'à ce qu'il se pose (30 s au plus).
    private func follow() {
        followTask?.cancel()
        followTask = Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                self.refresh()
                if !self.vpns.contains(where: \.status.isTransitioning) { return }
            }
        }
    }

    func refresh() {
        guard let store else { return }
        var found: [VPN] = []

        // VPN des réglages Réseau.
        if let prefs = SCPreferencesCreate(nil, "Encoche.VPN" as CFString, nil),
            let set = SCNetworkSetCopyCurrent(prefs),
            let services = SCNetworkSetCopyServices(set) as? [SCNetworkService]
        {
            for service in services where SCNetworkServiceGetEnabled(service) {
                guard let interface = SCNetworkServiceGetInterface(service),
                    let type = SCNetworkInterfaceGetInterfaceType(interface) as String?,
                    let serviceID = SCNetworkServiceGetServiceID(service) as String?
                else { continue }
                let subtype = SCNetworkInterfaceGetInterface(interface)
                    .flatMap { SCNetworkInterfaceGetInterfaceType($0) as String? }
                guard Self.isVPN(type: type, subtype: subtype),
                    let connection = SCNetworkConnectionCreateWithServiceID(nil, serviceID as CFString, nil, nil)
                else { continue }
                let status = Status(SCNetworkConnectionGetStatus(connection))
                let ipv4 =
                    status == .connected
                    ? SCDynamicStoreCopyValue(store, "State:/Network/Service/\(serviceID)/IPv4" as CFString) as? [String: Any]
                    : nil
                found.append(
                    VPN(
                        id: serviceID,
                        name: (SCNetworkServiceGetName(service) as String?) ?? "VPN",
                        status: status,
                        interface: ipv4?["InterfaceName"] as? String,
                        address: (ipv4?["Addresses"] as? [String])?.first,
                        isControllable: true))
            }
        }

        // Tunnels montés hors des réglages.
        let known = Set(found.compactMap(\.interface))
        // Une seule app de VPN ouverte : c'est elle qui a monté le tunnel.
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let apps = Self.tunnelApps.filter { running.contains($0.bundleID) }
        let app = apps.count == 1 ? apps[0] : nil
        let tunnels = keys(store).filter { key in
            let interface = Self.interface(inKey: key)
            return interface.map { Self.isTunnelInterface($0) && !known.contains($0) } ?? false
        }
        for key in tunnels {
            guard let interface = Self.interface(inKey: key),
                let value = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                let address = (value["Addresses"] as? [String])?.first
            else { continue }
            // Le nom de l'app quand elle n'a monté qu'un tunnel, sinon celui de l'interface.
            let name = tunnels.count == 1 ? app?.name : nil
            found.append(
                VPN(
                    id: interface, name: name ?? "VPN (\(interface))", status: .connected,
                    interface: interface, address: address, isControllable: false,
                    appBundleID: app?.bundleID))
        }

        found.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if found != vpns { vpns = found }
    }

    private func keys(_ store: SCDynamicStore) -> [String] {
        SCDynamicStoreCopyKeyList(store, "State:/Network/Interface/[^/]+/IPv4" as CFString) as? [String] ?? []
    }

    /// `utun8` dans `State:/Network/Interface/utun8/IPv4`.
    nonisolated static func interface(inKey key: String) -> String? {
        let parts = key.split(separator: "/")
        return parts.count == 5 ? String(parts[3]) : nil
    }

    /// Service des réglages Réseau qui est un VPN : IPSec (IKEv2, Cisco), VPN d'une app
    /// (NetworkExtension), ou PPP par-dessus L2TP/PPTP (et non PPPoE ou modem).
    nonisolated static func isVPN(type: String, subtype: String?) -> Bool {
        let tunnels: Set<String> = ["IPSec", "VPN", "L2TP", "PPTP"]
        if tunnels.contains(type) { return true }
        if type == "PPP", let subtype { return tunnels.contains(subtype) }
        return false
    }

    /// Interface de tunnel : `utun3`, `tun0`, `tap0`, `ppp0`, `ipsec0`.
    nonisolated static func isTunnelInterface(_ name: String) -> Bool {
        let prefix = name.prefix { $0.isLetter }
        let number = name.dropFirst(prefix.count)
        return ["utun", "tun", "tap", "ppp", "ipsec"].contains(String(prefix))
            && !number.isEmpty && number.allSatisfy(\.isNumber)
    }
}
