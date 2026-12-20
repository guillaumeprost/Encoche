import SwiftUI

/// Les sections de l'onglet : la pastille de la section choisie glisse de l'une à l'autre, et les
/// compteurs défilent quand ils changent.
struct ClickUpSectionBar: View {
    @Environment(ClickUpController.self) private var clickUp
    let counts: [ClickUpController.Section: Int]
    let select: (ClickUpController.Section) -> Void
    @Namespace private var namespace
    @State private var hovered: ClickUpController.Section?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ClickUpController.Section.allCases) { section in
                let selected = clickUp.section == section
                let count = counts[section] ?? 0
                Button {
                    select(section)
                } label: {
                    HStack(spacing: 4) {
                        Text(section.label)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .contentTransition(.numericText())
                                .padding(.horizontal, 5)
                                .frame(minWidth: 17, minHeight: 16)
                                .background(Capsule().fill(selected ? Color.white.opacity(0.25) : Color.clickUp.opacity(0.22)))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .foregroundStyle(selected ? Color.white : .primary.opacity(hovered == section ? 0.9 : 0.6))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background {
                        if selected {
                            Capsule()
                                .fill(Color.clickUp)
                                .matchedGeometryEffect(id: "section", in: namespace)
                        } else if hovered == section {
                            Capsule().fill(.primary.opacity(0.08))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? section : (hovered == section ? nil : hovered) }
            }
        }
        .padding(2)
        .background(Capsule().fill(.primary.opacity(0.06)))
        .animation(.snappy, value: clickUp.section)
        .animation(.snappy, value: counts)
        .animation(.easeOut(duration: 0.15), value: hovered)
    }
}

/// Case d'une tâche : la coche se dessine, la case se remplit et une onde part en la cochant.
struct ClickUpCheckbox: View {
    let checked: Bool
    let color: Color
    let large: Bool
    let action: () -> Void
    @State private var ripple = false
    @State private var hovering = false

    var body: some View {
        let size: CGFloat = large ? 16 : 13
        Button {
            if !checked {
                ripple = false
                withAnimation(.easeOut(duration: 0.45)) { ripple = true }
            }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { action() }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(color.opacity(checked ? 0.22 : (hovering ? 0.12 : 0)))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(color, lineWidth: 1.5)
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: large ? 9 : 8, weight: .heavy))
                        .foregroundStyle(color)
                        .transition(.symbolEffect(.drawOn))
                } else if hovering {
                    Image(systemName: "checkmark")
                        .font(.system(size: large ? 9 : 8, weight: .heavy))
                        .foregroundStyle(color.opacity(0.45))
                        .transition(.opacity)
                }
                // Onde de la coche.
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(color, lineWidth: 1.5)
                    .scaleEffect(ripple ? 2.1 : 1)
                    .opacity(ripple ? 0 : (checked ? 0.8 : 0))
                    .allowsHitTesting(false)
            }
            .frame(width: size, height: size)
            .scaleEffect(checked ? 1 : (hovering ? 1.08 : 1))
            .padding(2)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickUpPressStyle())
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: hovering)
        .help(checked ? String(localized: "Rendre son statut à la tâche") : String(localized: "Marquer comme terminée"))
    }
}

/// Un bouton s'enfonce un peu sous le clic.
struct ClickUpPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Petit bouton rond des actions au survol d'une tâche.
struct ClickUpHoverButton: View {
    let symbol: String
    let help: String
    var tint: Color = .primary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? tint : .primary.opacity(0.6))
                .frame(width: 22, height: 22)
                .background(Circle().fill(hovering ? tint.opacity(0.18) : Color.primary.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(ClickUpPressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(help)
    }
}

/// Ce que le champ de création a compris, en pastilles qui apparaissent au fil de la frappe.
struct ClickUpDraftChips: View {
    let draft: ClickUpDraft

    private struct Chip: Identifiable, Equatable {
        let id: String
        let symbol: String
        let text: String
        let color: Color
    }

    private var chips: [Chip] {
        var result: [Chip] = []
        let now = Date()
        if let due = draft.due {
            let day = ClickUpDraft(
                name: "", due: due, hasTime: false, priority: nil, list: nil, unknownList: nil, hasOptions: true)
            result.append(Chip(id: "day", symbol: "calendar", text: day.summary(now: now), color: .clickUp))
            if draft.hasTime {
                result.append(
                    Chip(
                        id: "time", symbol: "clock", text: due.formatted(date: .omitted, time: .shortened),
                        color: .clickUp))
            }
        } else {
            result.append(Chip(id: "day", symbol: "calendar.badge.minus", text: String(localized: "Sans échéance"), color: .secondary))
        }
        if let priority = draft.priority {
            let color: Color = priority == 1 ? .red : priority == 2 ? .orange : priority == 3 ? .blue : .gray
            result.append(
                Chip(id: "priority", symbol: "flag.fill", text: ClickUpQuickAdd.priorityName(priority), color: color))
        }
        if let list = draft.list {
            result.append(Chip(id: "list", symbol: "list.bullet", text: list.name, color: .teal))
        } else if let unknown = draft.unknownList {
            result.append(
                Chip(id: "list", symbol: "questionmark.circle", text: String(localized: "#\(unknown) introuvable"), color: .orange))
        }
        return result
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(chips) { chip in
                Label(chip.text, systemImage: chip.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(chip.color)
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(Capsule().fill(chip.color.opacity(0.16)))
                    .contentTransition(.numericText())
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: chips)
    }
}

extension View {
    /// Fond qui s'illumine brièvement (tâche créée ou déplacée) avant de revenir au survol normal.
    func clickUpHighlight(_ active: Bool, hovering: Bool) -> some View {
        background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(active ? Color.clickUp.opacity(0.22) : .primary.opacity(hovering ? 0.08 : 0))
        )
        .animation(.easeOut(duration: active ? 0.15 : 0.9), value: active)
    }
}

/// Petit tremblement horizontal, à chaque changement de `trigger` (création refusée…).
struct ClickUpShake: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, offset in
            view.offset(x: offset)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-7, duration: 0.06)
                LinearKeyframe(6, duration: 0.07)
                LinearKeyframe(-4, duration: 0.07)
                LinearKeyframe(2, duration: 0.06)
                SpringKeyframe(0, duration: 0.15)
            }
        }
    }
}
