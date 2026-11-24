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
    @Environment(AppSettings.self) private var settings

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
        let end = "\(event.title) · jusqu'à \(event.end.formatted(date: .omitted, time: .shortened))"
        guard let next else { return end }
        return end + "\nEnsuite : \(next.title) à \(next.start.formatted(date: .omitted, time: .shortened))"
    }

    /// « reste 12 min », « reste 1 h 05 ».
    static func remainingText(_ seconds: TimeInterval) -> String {
        // Même arrondi que l'onglet Calendrier (« encore 29 min »).
        let minutes = max(Int(seconds / 60) + 1, 0)
        if minutes < 60 { return "reste \(minutes) min" }
        return "reste \(minutes / 60) h \(String(format: "%02d", minutes % 60))"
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
        .help(showsBattery ? accessory.name : "\(accessory.name) · cliquer pour la batterie")
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

