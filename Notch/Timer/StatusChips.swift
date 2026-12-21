import SwiftUI

/// En haut à gauche de l'encoche ouverte : le bouton minuteur (qui affiche le minuteur en cours),
/// le bouton Sidecar et le mode Concentration actif ; pendant une visio, micro, caméra et quitter.
/// Ils se réduisent à leur icône quand la place manque (encoche physique au milieu).
struct StatusChips: View {
    @Environment(FocusMonitor.self) private var focus
    @Environment(TimerController.self) private var timer
    @Environment(MeetingController.self) private var meeting
    @Environment(CalendarController.self) private var calendar
    @Environment(BluetoothMonitor.self) private var bluetooth
    @Environment(VPNMonitor.self) private var vpn
    @Environment(WhatsApp.self) private var whatsApp
    @Environment(IMessage.self) private var iMessage
    @Environment(AppSettings.self) private var settings
    @Environment(ClickUpController.self) private var clickUp

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chips(.full)
            chips(.compact)
            // Pendant une visio, s'il manque encore de la place : seulement les commandes d'appel.
            chips(.callOnly)
        }
        .animation(.snappy, value: focus.activeMode)
        .animation(.snappy, value: timer.isActive)
        .animation(.snappy, value: meeting.isInCall)
        .animation(.snappy, value: bluetooth.accessories)
        .animation(.snappy, value: vpn.vpns)
        .animation(.snappy, value: whatsApp.unread > 0)
        .animation(.snappy, value: iMessage.unread > 0)
        .animation(.snappy, value: clickUp.tracking)
    }

    /// Du plus complet au plus serré.
    enum Density { case full, compact, callOnly }

    private func chips(_ density: Density) -> some View {
        let compact = density != .full
        return HStack(spacing: 6) {
            // Pendant un appel, les commandes de visio prennent la place du minuteur et de Sidecar.
            if meeting.isInCall {
                MeetingControls()
                if density != .callOnly, let event = calendar.currentMeeting {
                    CurrentMeetingChip(event: event, next: calendar.followingMeeting, compact: compact)
                }
            } else {
                TimerMenu()
                FocusGuardButton()
                SidecarButton()
            }
            if let mode = focus.activeMode, density != .callOnly {
                HStack(spacing: 4) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 10, weight: .semibold))
                    if !compact {
                        Text(mode.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(.indigo)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(Color.indigo.opacity(0.18)))
                .help("Concentration : \(mode.name)")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            if clickUp.tracking != nil, density != .callOnly {
                ClickUpTrackingChip(compact: compact)
            }
            if settings.showVPNChip, !vpn.vpns.isEmpty, density != .callOnly {
                VPNChip(compact: compact)
            }
            if settings.showWhatsAppChip, whatsApp.unread > 0, density != .callOnly {
                WhatsAppChip(compact: compact)
            }
            if settings.showMessagesChip, iMessage.unread > 0, density != .callOnly {
                IMessageChip(compact: compact)
            }
            if settings.showAirPodsChip, density != .callOnly {
                ForEach(bluetooth.accessories) { accessory in
                    AccessoryChip(accessory: accessory, compact: compact)
                }
            }
        }
        .fixedSize()
    }
}

/// Pendant une visio : la réunion du calendrier en cours et le temps qui reste.
private struct CurrentMeetingChip: View {
    @Environment(CalendarController.self) private var calendar
    let event: CalendarEvent
    let next: CalendarEvent?
    let compact: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = event.end.timeIntervalSince(context.date)
            let ending = remaining <= CalendarController.endWarning
            HStack(spacing: 5) {
                Circle().fill(event.color).frame(width: 6, height: 6)
                if !compact {
                    Text(event.title)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                }
                Text(Self.remainingText(remaining))
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ending ? .orange : .secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(event.color.opacity(0.18)))
            .contentShape(Capsule())
            .onTapGesture { calendar.open(event) }
            .help(help)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    private var help: String {
        let end = String(localized: "\(event.title) · jusqu'à \(event.end.formatted(date: .omitted, time: .shortened))")
        guard let next else { return end }
        return end + String(localized: "\nEnsuite : \(next.title) à \(next.start.formatted(date: .omitted, time: .shortened))")
    }

    /// « reste 12 min », « reste 1 h 05 ».
    static func remainingText(_ seconds: TimeInterval) -> String {
        // Même arrondi que l'onglet Calendrier (« encore 29 min »).
        let minutes = max(Int(seconds / 60) + 1, 0)
        if minutes < 60 { return String(localized: "reste \(minutes) min") }
        return String(localized: "reste \(minutes / 60) h \(String(format: "%02d", minutes % 60))")
    }
}

/// Casque ou AirPods connectés : l'icône seule ; un clic dessus affiche la batterie
/// (écouteurs, et boîtier en version complète), un autre la masque.
private struct AccessoryChip: View {
    @Environment(BluetoothMonitor.self) private var bluetooth
    let accessory: BluetoothMonitor.Accessory
    let compact: Bool

    private var showsBattery: Bool { bluetooth.revealedBattery.contains(accessory.id) }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: accessory.symbol)
                .font(.system(size: 11, weight: .semibold))
            if showsBattery {
                if let battery = accessory.battery {
                    BatteryLevelsView(levels: battery, compact: compact)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(.primary.opacity(showsBattery ? 0.16 : 0.1)))
        .contentShape(Capsule())
        .onTapGesture { withAnimation(.snappy) { bluetooth.toggleBattery(of: accessory) } }
        .animation(.snappy, value: accessory.battery)
        .help(showsBattery ? accessory.name : String(localized: "\(accessory.name) · cliquer pour la batterie"))
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

/// VPN : un bouclier vert avec le nom du VPN connecté (ou leur nombre), discret quand
/// aucun ne l'est ; un clic liste chacun avec un interrupteur, son interface et son adresse.
private struct VPNChip: View {
    @Environment(VPNMonitor.self) private var vpn
    let compact: Bool
    @State private var hovering = false

    var body: some View {
        let active = vpn.connections
        Menu {
            Section("VPN") {
                ForEach(vpn.vpns) { item in
                    if item.isControllable {
                        Toggle(
                            isOn: Binding(
                                get: { item.status == .connected || item.status == .connecting },
                                set: { vpn.setConnected($0, item) })
                        ) {
                            Text(item.name)
                            Text(Self.details(item))
                        }
                        .disabled(item.status.isTransitioning)
                    } else if item.appBundleID != nil {
                        Button {
                            vpn.openApp(of: item)
                        } label: {
                            Text(item.name)
                            Text(String(localized: "\(Self.details(item)) · ouvrir l'app pour le couper"))
                        }
                    } else {
                        Button {
                        } label: {
                            Text(item.name)
                            Text(String(localized: "\(Self.details(item)) · géré par son app"))
                        }
                        .disabled(true)
                    }
                }
            }
            Divider()
            Button("Réglages VPN…") { VPNMonitor.openSettings() }
        } label: {
            label(active: active)
        }
        .plainMenu()
        .onHover { hovering = $0 }
        .help(
            active.isEmpty
                ? String(localized: "VPN : aucun connecté · cliquer pour en connecter un")
                : active.count > 1
                    ? String(localized: "VPN connectés : \(active.map(\.name).joined(separator: ", "))")
                    : String(localized: "VPN connecté : \(active.map(\.name).joined(separator: ", "))")
        )
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    @ViewBuilder
    private func label(active: [VPNMonitor.VPN]) -> some View {
        if active.isEmpty {
            Image(systemName: "shield")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 22)
                .background(Capsule().fill(.primary.opacity(hovering ? 0.12 : 0)))
                .opacity(hovering ? 1 : 0.6)
                .contentShape(Capsule())
        } else {
            let busy = active.contains(where: \.status.isTransitioning)
            let tint: Color = busy ? .orange : .green
            HStack(spacing: 4) {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10, weight: .semibold))
                }
                if !compact {
                    Text(active.count == 1 ? active[0].name : String(localized: "\(active.count) VPN"))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 120, alignment: .leading)
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(tint.opacity(hovering ? 0.26 : 0.16)))
            .contentShape(Capsule())
        }
    }

    /// « utun4 · 10.8.0.2 », « Connexion… », « Déconnecté ».
    static func details(_ vpn: VPNMonitor.VPN) -> String {
        switch vpn.status {
        case .disconnected: return String(localized: "Déconnecté")
        case .connecting: return String(localized: "Connexion…")
        case .disconnecting: return String(localized: "Déconnexion…")
        case .connected:
            let parts = [vpn.interface, vpn.address].compactMap { $0 }
            return parts.isEmpty ? String(localized: "Connecté") : parts.joined(separator: " · ")
        }
    }
}
