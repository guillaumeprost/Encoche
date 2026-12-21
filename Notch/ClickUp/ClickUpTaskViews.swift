import SwiftUI

/// Message passager en haut de l'onglet : une action refusée par ClickUp (orange), ou une confirmation.
struct ClickUpNoticeBar: View {
    @Environment(ClickUpController.self) private var clickUp
    let notice: ClickUpNotice

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(notice.text)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(2)
            Spacer(minLength: 0)
            Button(action: clickUp.dismissNotice) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(0.6)
        }
        .foregroundStyle(notice.isError ? Color.orange : Color.clickUp)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill((notice.isError ? Color.orange : Color.clickUp).opacity(0.14))
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Le temps du chrono en cours, sur la ligne de sa tâche.
struct ClickUpTrackingBadge: View {
    @Environment(ClickUpController.self) private var clickUp
    let tracking: ClickUpTracking
    let now: Date
    let large: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Button(action: clickUp.stopTracking) {
                HStack(spacing: 3) {
                    Image(systemName: "stopwatch.fill")
                        .font(.system(size: large ? 10 : 8.5, weight: .semibold))
                        .symbolEffect(.pulse, options: .repeating)
                    if large {
                        Text(ClickUpTrackingChip.elapsed(since: tracking.start, now: context.date))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    }
                }
                .foregroundStyle(Color.clickUp)
                .padding(.horizontal, large ? 7 : 4)
                .frame(height: large ? 20 : 16)
                .background(Capsule().fill(Color.clickUp.opacity(0.16)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Chrono ClickUp en cours : cliquer pour l'arrêter")
        }
    }
}

/// En haut de l'encoche ouverte : la tâche chronométrée dans ClickUp et son temps ; un clic l'arrête.
struct ClickUpTrackingChip: View {
    @Environment(ClickUpController.self) private var clickUp
    let compact: Bool

    var body: some View {
        if let tracking = clickUp.tracking {
            Menu {
                Text(tracking.taskName)
                Button("Arrêter le chrono", systemImage: "stop.circle") { clickUp.stopTracking() }
                Button("Ouvrir la tâche", systemImage: "arrow.up.forward.app") { clickUp.open(taskID: tracking.taskID) }
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 4) {
                        Image(systemName: "stopwatch.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .symbolEffect(.pulse, options: .repeating)
                        Text(Self.elapsed(since: tracking.start, now: context.date))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .contentTransition(.numericText())
                            .animation(.snappy, value: context.date)
                        if !compact {
                            Text(tracking.taskName)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .frame(maxWidth: 110, alignment: .leading)
                        }
                    }
                    .foregroundStyle(Color.clickUp)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Color.clickUp.opacity(0.18)))
                    .contentShape(Capsule())
                }
            }
            .plainMenu()
            .help("Chrono ClickUp · \(tracking.taskName)")
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    /// « 4:05 », « 1:02:09 ».
    nonisolated static func elapsed(since start: Date, now: Date) -> String {
        let seconds = max(Int(now.timeIntervalSince(start)), 0)
        let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// Nouvelle échéance précise (jour, et heure au choix) pour une tâche.
struct ClickUpScheduleEditor: View {
    @Environment(ClickUpController.self) private var clickUp
    @State private var date = Date()
    @State private var withTime = false

    var body: some View {
        if let task = clickUp.schedulingTask {
            VStack(alignment: .leading, spacing: 10) {
                ClickUpEditorHeader(title: String(localized: "Nouvelle échéance"), subtitle: task.name) { clickUp.schedulingTask = nil }
                HStack(alignment: .top, spacing: 16) {
                    DatePicker("Jour", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .frame(width: 220)
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("À une heure précise", isOn: $withTime.animation(.snappy))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        if withTime {
                            DatePicker("Heure", selection: $date, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                                .fixedSize()
                        }
                        Spacer(minLength: 0)
                        HStack {
                            Button("Annuler") { clickUp.schedulingTask = nil }
                            Button("Reporter") {
                                let due =
                                    withTime
                                    ? date : Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: date)
                                clickUp.schedulingTask = nil
                                withAnimation(.snappy) { clickUp.reschedule(task, to: due, hasTime: withTime) }
                            }
                            .keyboardShortcut(.defaultAction)
                            .tint(.clickUp)
                        }
                        .controlSize(.small)
                    }
                    .font(.system(size: 12))
                }
            }
            .onAppear {
                date = task.due ?? Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                withTime = task.hasTime
            }
        }
    }
}

/// Sous-tâches proposées par Claude, à cocher avant de les créer.
struct ClickUpBreakdownView: View {
    @Environment(ClickUpController.self) private var clickUp
    /// Les sous-tâches apparaissent l'une après l'autre.
    @State private var appeared = false

    var body: some View {
        if let breakdown = clickUp.breakdown {
            VStack(alignment: .leading, spacing: 8) {
                ClickUpEditorHeader(title: String(localized: "Découper avec Claude"), subtitle: breakdown.task.name) {
                    clickUp.breakdown = nil
                }
                switch breakdown.phase {
                case .loading:
                    VStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.claude)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                        Text("Claude lit la tâche…").font(.system(size: 12))
                    }
                    .foregroundStyle(.primary.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready, .creating:
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(breakdown.items.enumerated()), id: \.offset) { index, item in
                                Button {
                                    clickUp.toggleSubtask(index)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(
                                            systemName: breakdown.selected.contains(index)
                                                ? "checkmark.square.fill" : "square"
                                        )
                                        .contentTransition(.symbolEffect(.replace))
                                        .font(.system(size: 13))
                                        .foregroundStyle(breakdown.selected.contains(index) ? Color.clickUp : .primary.opacity(0.4))
                                        Text(item)
                                            .font(.system(size: 13))
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 3)
                                    .padding(.horizontal, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .opacity(appeared ? 1 : 0)
                                .offset(x: appeared ? 0 : 14)
                                .animation(.snappy.delay(Double(index) * 0.06), value: appeared)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .onAppear { appeared = true }
                    HStack {
                        Spacer()
                        if breakdown.phase == .creating { ProgressView().controlSize(.small) }
                        Button(createLabel(breakdown.selected.count)) { clickUp.createSubtasks() }
                            .keyboardShortcut(.defaultAction)
                            .tint(.clickUp)
                            .disabled(breakdown.selected.isEmpty || breakdown.phase == .creating)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func createLabel(_ count: Int) -> String {
        count <= 1 ? String(localized: "Créer la sous-tâche") : String(localized: "Créer les \(count) sous-tâches")
    }
}

/// Titre d'un panneau de l'onglet, avec un bouton pour revenir.
struct ClickUpEditorHeader: View {
    let title: String
    let subtitle: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Revenir")
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
