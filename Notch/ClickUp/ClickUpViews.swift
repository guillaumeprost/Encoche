import SwiftUI

/// Onglet ClickUp : mes tâches du jour (à cocher), l'activité récente, le chat et mes notifications.
struct ClickUpTab: View {
    @Environment(ClickUpController.self) private var clickUp
    @Environment(ClickUpChat.self) private var chat
    @Environment(AppSettings.self) private var settings
    @Environment(AlertCenter.self) private var alerts

    /// Notifications de l'app ClickUp relayées par Encoche (l'API n'expose pas la boîte de réception).
    private var notifications: [NotchAlert] {
        alerts.history.filter { alert in
            if case .app(let bundleID) = alert.icon { return bundleID == ClickUpController.bundleID }
            return false
        }
    }

    var body: some View {
        switch clickUp.state {
        case .noToken:
            AccessPrompt(
                symbol: Self.symbol, message: String(localized: "Relie ClickUp pour voir tes tâches ici"),
                button: String(localized: "Ouvrir les Réglages"),
                action: settings.openSettings)
        case .failed(let message) where clickUp.tasks.isEmpty:
            AccessPrompt(symbol: Self.symbol, message: message, button: String(localized: "Réessayer")) { clickUp.refresh() }
        default:
            VStack(alignment: .leading, spacing: 10) {
                if clickUp.schedulingTask != nil {
                    ClickUpScheduleEditor().transition(Self.panelTransition)
                } else if clickUp.breakdown != nil {
                    ClickUpBreakdownView().transition(Self.panelTransition)
                } else {
                    header
                    if let notice = clickUp.notice { ClickUpNoticeBar(notice: notice) }
                    // Chaque section glisse depuis le côté de son bouton.
                    VStack(alignment: .leading, spacing: 10) {
                        switch clickUp.section {
                        case .todo:
                            ClickUpTaskList(large: true)
                            NewClickUpTaskField()
                        case .activity:
                            ClickUpActivityList()
                        case .chat:
                            ClickUpChatView()
                        case .notifications:
                            ClickUpNotificationList(notifications: notifications)
                        }
                    }
                    .id(clickUp.section)
                    .transition(.push(from: sectionForward ? .trailing : .leading).combined(with: .opacity))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
                }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(.snappy, value: clickUp.notice)
            .animation(.snappy, value: clickUp.schedulingTask?.id)
            .animation(.snappy, value: clickUp.breakdown == nil)

            .task { await chat.refreshChannels(unlessWithin: 60) }
        }
    }

    static let symbol = NotchTab.clickUp.symbol
    /// Les panneaux (date, découpage) arrivent par la droite, comme une page suivante.
    static let panelTransition = AnyTransition.asymmetric(
        insertion: .move(edge: .trailing).combined(with: .opacity),
        removal: .move(edge: .trailing).combined(with: .opacity))

    /// La section choisie est à droite de la précédente.
    @State private var sectionForward = true

    private var header: some View {
        HStack(spacing: 6) {
            ClickUpSectionBar(
                counts: [.todo: clickUp.pendingCount, .chat: chat.newCount, .notifications: notifications.count]
            ) { section in
                let all = ClickUpController.Section.allCases
                sectionForward = (all.firstIndex(of: section) ?? 0) > (all.firstIndex(of: clickUp.section) ?? 0)
                withAnimation(.snappy) { clickUp.section = section }
            }
            Spacer(minLength: 0)
            if clickUp.section == .todo, !clickUp.customStatuses.isEmpty {
                InProgressStatusesMenu()
            }
            Button(action: clickUp.openApp) {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary.opacity(0.6))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Ouvrir ClickUp")
        }
        .animation(.snappy, value: clickUp.pendingCount)
    }
}

/// Choix des statuts qui comptent comme « en cours » : leurs tâches sans échéance s'affichent.
private struct InProgressStatusesMenu: View {
    @Environment(ClickUpController.self) private var clickUp

    var body: some View {
        Menu {
            Section("Sans échéance, afficher les tâches en…") {
                ForEach(clickUp.customStatuses) { status in
                    Toggle(
                        isOn: Binding(
                            get: { clickUp.isActiveStatus(status) },
                            set: { _ in
                                withAnimation(.snappy) { clickUp.toggleActiveStatus(status) }
                            })
                    ) {
                        Text(status.name)
                    }
                }
            }
            if clickUp.activeStatuses != nil {
                Divider()
                Button("Tous les statuts") { withAnimation(.snappy) { clickUp.resetActiveStatuses() } }
            }
        } label: {
            Image(
                systemName: clickUp.activeStatuses == nil
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            )
            .font(.system(size: 13))
            .foregroundStyle(clickUp.activeStatuses == nil ? Color.primary.opacity(0.6) : Color.clickUp)
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Statuts « en cours » (tâches sans échéance)")
    }
}

/// Mes tâches modifiées ces 7 derniers jours, la plus récente en haut.
private struct ClickUpActivityList: View {
    @Environment(ClickUpController.self) private var clickUp

    var body: some View {
        if clickUp.recentTasks.isEmpty {
            EmptyClickUpState(
                symbol: "clock.arrow.circlepath", text: String(localized: "Aucune activité cette semaine"),
                loading: clickUp.state == .loading)
        } else {
            TimelineView(.everyMinute) { context in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(clickUp.recentTasks) { task in
                            ClickUpActivityRow(task: task, now: context.date)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            .animation(.snappy, value: clickUp.recentTasks)
        }
    }
}

private struct ClickUpActivityRow: View {
    @Environment(ClickUpController.self) private var clickUp
    let task: ClickUpTask
    let now: Date
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(task.statusColor)
                .frame(width: 9, height: 9)
                .padding(.horizontal, 4)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .lineLimit(1)
                Text([task.status, task.listName].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.5))
                    .lineLimit(1)
                if let comment = clickUp.latestComments[task.id] {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: comment.mentionsMe ? "at" : "text.bubble")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(comment.mentionsMe ? Color.clickUp : .primary.opacity(0.45))
                        Text("\(comment.author) : \(comment.text.replacingOccurrences(of: "\n", with: " "))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(comment.mentionsMe ? 0.85 : 0.6))
                            .lineLimit(2)
                    }
                    .help(comment.mentionsMe ? String(localized: "Tu es mentionné") : String(localized: "Dernier commentaire"))
                }
            }
            Spacer(minLength: 8)
            if let updated = clickUp.latestComments[task.id]?.date ?? task.updated {
                Text(updated, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.45))
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(hovering ? 0.08 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { clickUp.open(task) }
        .help("Ouvrir dans ClickUp")
    }
}

/// Les notifications envoyées par l'app ClickUp, relayées dans l'encoche.
private struct ClickUpNotificationList: View {
    let notifications: [NotchAlert]

    var body: some View {
        if notifications.isEmpty {
            EmptyClickUpState(symbol: "bell.slash", text: String(localized: "Aucune notification ClickUp"), loading: false)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 4) {
                    ForEach(notifications) { HistoryRow(alert: $0) }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct EmptyClickUpState: View {
    let symbol: String
    let text: String
    let loading: Bool

    var body: some View {
        VStack(spacing: 4) {
            if loading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol).font(.system(size: 20))
                Text(text).font(.system(size: 12))
            }
        }
        .foregroundStyle(.primary.opacity(0.4))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Champ pour créer une tâche, avec le choix de la liste à gauche. La date, l'heure, la priorité
/// et la liste se tapent dans le nom (« demain 14h !urgent #Mobile ») ; sans date : aujourd'hui.
private struct NewClickUpTaskField: View {
    @Environment(ClickUpController.self) private var clickUp
    @State private var name = ""
    @State private var failed = false
    /// Le champ tremble quand la tâche n'a pas pu être créée.
    @State private var shakes = 0
    @FocusState private var focused: Bool

    private var draft: ClickUpDraft { ClickUpQuickAdd.parse(name, lists: clickUp.lists) }
    /// Une liste est choisie, à gauche ou par « #… ».
    private var hasList: Bool { clickUp.targetList != nil || draft.list != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if draft.hasOptions, !name.isEmpty {
                ClickUpDraftChips(draft: draft)
                    .padding(.horizontal, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            field
        }
        .animation(.snappy, value: draft.hasOptions)
    }

    private var field: some View {
        HStack(spacing: 8) {
            listMenu
            TextField(
                clickUp.targetList == nil
                    ? String(localized: "Tâche #liste (demain 14h !urgent)…")
                    : String(localized: "Nouvelle tâche (demain 14h !urgent #liste)…"),
                text: $name
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .focused($focused)
            .onSubmit(create)
            .onExitCommand { focused = false }
            .onChange(of: name) { failed = false }

            if failed {
                Label("Non créée", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }
            if clickUp.isCreating {
                ProgressView().controlSize(.small)
            } else if !draft.name.isEmpty, hasList {
                Button(action: create) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.clickUp)
                }
                .buttonStyle(ClickUpPressStyle())
                .transition(.scale.combined(with: .opacity))
                .help("Créer la tâche")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(.primary.opacity(focused ? 0.11 : 0.08)))
        .overlay(Capsule().strokeBorder(Color.clickUp.opacity(focused ? 0.5 : 0), lineWidth: 1))
        .modifier(ClickUpShake(trigger: shakes))
        .animation(.snappy(duration: 0.2), value: focused)
        .animation(.snappy(duration: 0.2), value: draft.name.isEmpty)
        .animation(.snappy(duration: 0.2), value: clickUp.isCreating)
        .onAppear {
            clickUp.loadListsIfNeeded()
            if clickUp.wantsNewTaskFocus {
                clickUp.wantsNewTaskFocus = false
                focused = true
            }
        }
    }

    /// Les listes, rangées par espace (et dossier).
    private var listMenu: some View {
        Menu {
            if clickUp.lists.isEmpty {
                Text("Chargement des listes…")
            }
            let groups = Dictionary(grouping: clickUp.lists, by: \.path)
            ForEach(groups.keys.sorted(), id: \.self) { path in
                Section(path) {
                    ForEach(groups[path] ?? []) { list in
                        Button {
                            clickUp.targetList = list
                            focused = true
                        } label: {
                            if list.id == clickUp.targetList?.id {
                                Label(list.name, systemImage: "checkmark")
                            } else {
                                Text(list.name)
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Actualiser les listes", systemImage: "arrow.clockwise") { clickUp.loadListsIfNeeded(force: true) }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                Text(clickUp.targetList?.name ?? String(localized: "Liste"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.clickUp)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Liste où créer la tâche (ou « #nom » dans le texte)")
    }

    private func create() {
        let text = name
        Task {
            if await clickUp.createTask(from: text) {
                if name == text { name = "" }
            } else {
                failed = true
                shakes += 1
            }
        }
    }
}

/// Petite colonne de tâches ClickUp sur l'Accueil, sous les rappels.
struct ClickUpColumn: View {
    @Environment(ClickUpController.self) private var clickUp
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ClickUpLogo().frame(width: 12, height: 12)
                Text("ClickUp")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.7))
                let (late, current) = ClickUpController.split(clickUp.tasks.filter { !$0.isCompleted }, now: Date())
                if !current.isEmpty {
                    Text("\(current.count)")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.clickUp)
                }
                if !late.isEmpty {
                    // Les retards restent dans l'onglet : un clic y mène, groupe déplié.
                    Button {
                        clickUp.section = .todo
                        clickUp.showsLateTasks = true
                        settings.tab = .clickUp
                    } label: {
                        Text("\(late.count) en retard")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .help("Voir les tâches en retard")
                }
                Spacer(minLength: 0)
                Button {
                    clickUp.wantsNewTaskFocus = true
                    settings.tab = .clickUp
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.primary.opacity(0.5))
                        .frame(width: 18, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Nouvelle tâche ClickUp")
            }
            .padding(.horizontal, 4)
            ClickUpTaskList(large: false)
        }
        .foregroundStyle(.primary)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Liste des tâches, avec un message quand il n'y a rien à faire. Dans l'onglet, les retards
/// sont repliés dans un groupe en haut ; sur l'Accueil, seulement le jour et l'en-cours.
private struct ClickUpTaskList: View {
    @Environment(ClickUpController.self) private var clickUp
    let large: Bool

    /// Une tâche arrive d'en haut et part en glissant sur le côté (reportée, terminée ailleurs…).
    static let rowTransition = AnyTransition.asymmetric(
        insertion: .move(edge: .top).combined(with: .opacity),
        removal: .move(edge: .trailing).combined(with: .opacity))

    var body: some View {
        let (late, current) = ClickUpController.split(clickUp.tasks, now: Date())
        if clickUp.tasks.isEmpty || (!large && current.isEmpty) {
            VStack(spacing: 4) {
                if clickUp.state == .loading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: large ? 20 : 15))
                        .symbolEffect(.bounce, value: clickUp.tasks.isEmpty)
                    Text(clickUp.tasks.isEmpty ? String(localized: "Rien à faire") : String(localized: "Rien pour aujourd'hui"))
                        .font(.system(size: large ? 12 : 11))
                }
            }
            .foregroundStyle(.primary.opacity(0.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TimelineView(.everyMinute) { context in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: large ? 4 : 2) {
                        if large, !late.isEmpty {
                            LateGroupHeader(count: late.filter { !$0.isCompleted }.count)
                            if clickUp.showsLateTasks {
                                ForEach(late) { task in
                                    ClickUpTaskRow(task: task, now: context.date, large: large)
                                        .transition(Self.rowTransition)
                                }
                            }
                        }
                        if large, !late.isEmpty, current.isEmpty {
                            Text("Rien pour aujourd'hui")
                                .font(.system(size: 12))
                                .foregroundStyle(.primary.opacity(0.4))
                                .padding(.horizontal, 6)
                                .padding(.top, 4)
                        }
                        ForEach(current) { task in
                            ClickUpTaskRow(task: task, now: context.date, large: large)
                                .transition(Self.rowTransition)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: clickUp.tasks)
            .animation(.snappy, value: clickUp.showsLateTasks)
        }
    }
}

/// « En retard · 32 », qui déplie ou replie les tâches d'un jour passé.
private struct LateGroupHeader: View {
    @Environment(ClickUpController.self) private var clickUp
    let count: Int
    @State private var hovering = false

    var body: some View {
        Button {
            clickUp.showsLateTasks.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(clickUp.showsLateTasks ? 90 : 0))
                    .frame(width: 20)
                Text("En retard")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                Spacer(minLength: 0)
                if !clickUp.showsLateTasks {
                    Text("Clic droit sur une tâche pour la reporter")
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.4))
                }
            }
            .foregroundStyle(.red)
            .padding(.vertical, 4)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.primary.opacity(hovering ? 0.08 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(
            clickUp.showsLateTasks ? String(localized: "Replier les tâches en retard") : String(localized: "Afficher les tâches en retard"))
    }
}

private struct ClickUpTaskRow: View {
    @Environment(ClickUpController.self) private var clickUp
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    let task: ClickUpTask
    let now: Date
    let large: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: large ? 9 : 6) {
            ClickUpCheckbox(checked: task.isCompleted, color: task.statusColor, large: large) { clickUp.toggle(task) }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let color = task.priorityColor {
                        Image(systemName: "flag.fill")
                            .font(.system(size: large ? 9 : 8))
                            .foregroundStyle(color)
                    }
                    Text(task.name)
                        .font(.system(size: large ? 13.5 : 11.5, weight: .medium))
                        .strikethrough(task.isCompleted)
                        .lineLimit(1)
                }
                if let detail {
                    Text(detail)
                        .font(.system(size: large ? 11.5 : 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(task.isOverdue(now: now) ? Color.red : .primary.opacity(0.5))
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 0)
            if let tracking = clickUp.tracking, tracking.taskID == task.id {
                ClickUpTrackingBadge(tracking: tracking, now: now, large: large)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            // Au survol : reporter à demain, le chrono, et le reste du menu.
            if large, hovering, !task.isCompleted {
                HStack(spacing: 4) {
                    ClickUpHoverButton(symbol: "sunrise", help: String(localized: "Reporter à demain"), tint: .orange) {
                        withAnimation(.snappy) { clickUp.postpone(task, to: .tomorrow) }
                    }
                    if clickUp.tracking?.taskID != task.id {
                        ClickUpHoverButton(symbol: "stopwatch", help: String(localized: "Lancer le chrono ClickUp"), tint: .clickUp) {
                            withAnimation(.snappy) { clickUp.startTracking(task) }
                        }
                    }
                    Menu {
                        menu
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.primary.opacity(0.6))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.primary.opacity(0.07)))
                            .contentShape(Circle())
                    }
                    .plainMenu()
                    .help("Statut, report, Pomodoro, Claude…")
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.vertical, large ? 4 : 2)
        .padding(.horizontal, 4)
        .clickUpHighlight(clickUp.highlightedTaskID == task.id, hovering: hovering)
        .opacity(task.isCompleted ? 0.45 : 1)
        .contentShape(Rectangle())
        .onHover { over in withAnimation(.snappy(duration: 0.2)) { hovering = over } }
        .animation(.snappy, value: clickUp.tracking?.taskID)
        .onTapGesture { clickUp.open(task) }
        .help("Ouvrir dans ClickUp")
        .contextMenu { menu }
    }

    @ViewBuilder
    private var menu: some View {
        let statuses = clickUp.statuses(for: task)
        if !statuses.isEmpty {
            Menu {
                ForEach(statuses) { status in
                    Button {
                        withAnimation(.snappy) { clickUp.setStatus(task, to: status) }
                    } label: {
                        if status.name == task.status {
                            Label(status.name, systemImage: "checkmark")
                        } else {
                            Text(status.name)
                        }
                    }
                }
            } label: {
                Label("Statut", systemImage: "circle.dashed")
            }
        }
        Section("Reporter") {
            ForEach(ClickUpController.Postponement.allCases) { postponement in
                Button(postponement.label, systemImage: postponement.symbol) {
                    withAnimation(.snappy) { clickUp.postpone(task, to: postponement) }
                }
            }
            Button("Choisir une date…", systemImage: "calendar") { withAnimation(.snappy) { clickUp.schedulingTask = task } }
        }
        Section("Temps") {
            Button("Pomodoro sur cette tâche", systemImage: "brain.head.profile") { clickUp.startPomodoro(on: task) }
            if clickUp.tracking?.taskID == task.id {
                Button("Arrêter le chrono", systemImage: "stop.circle") { clickUp.stopTracking() }
            } else {
                Button("Lancer le chrono", systemImage: "stopwatch") { clickUp.startTracking(task) }
            }
        }
        Section("Claude") {
            Button("Résumer", systemImage: "text.alignleft") { clickUp.summarize(task) }
            Button("Découper en sous-tâches", systemImage: "list.bullet.indent") {
                withAnimation(.snappy) { clickUp.breakDown(task) }
            }
            Menu {
                ForEach(claudeCode.recentProjects.prefix(6), id: \.self) { cwd in
                    Button(ClaudeCodeSession.projectName(for: cwd)) { clickUp.startClaudeSession(on: task, in: cwd) }
                }
                if !claudeCode.recentProjects.isEmpty { Divider() }
                Button("Choisir un dossier…") {
                    if let cwd = ClaudeTabField.chooseFolder() { clickUp.startClaudeSession(on: task, in: cwd) }
                }
            } label: {
                Label("Démarrer avec Claude Code", systemImage: "terminal")
            }
        }
        Divider()
        Button("Ouvrir dans ClickUp", systemImage: "arrow.up.forward.app") { clickUp.open(task) }
    }

    /// Échéance (ou retard), puis dans l'onglet le statut et la liste.
    private var detail: String? {
        var parts: [String] = []
        if let due = task.due {
            if due < Calendar.current.startOfDay(for: now) {
                parts.append(String(localized: "En retard · \(due.formatted(.dateTime.day().month(.abbreviated)))"))
            } else if task.hasTime {
                parts.append(due.formatted(date: .omitted, time: .shortened))
            }
        }
        if large {
            if !task.status.isEmpty { parts.append(task.status) }
            if !task.listName.isEmpty { parts.append(task.listName) }
        } else if task.due == nil, !task.status.isEmpty {
            parts.append(task.status)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension Color {
    /// Violet de ClickUp.
    static let clickUp = Color(red: 0.48, green: 0.41, blue: 0.93)
}

/// Le logo de ClickUp : un chevron vers le haut et une courbe en dessous, chacun dans son dégradé.
struct ClickUpLogo: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height)
            let origin = CGPoint(x: (size.width - s) / 2, y: (size.height - s) / 2)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * s, y: origin.y + y * s) }
            let style = StrokeStyle(lineWidth: s * 0.15, lineCap: .round, lineJoin: .round)

            var chevron = Path()
            chevron.move(to: point(0.2, 0.48))
            chevron.addLine(to: point(0.5, 0.22))
            chevron.addLine(to: point(0.8, 0.48))
            context.stroke(
                chevron,
                with: .linearGradient(
                    Gradient(colors: [Color(red: 1, green: 0.01, blue: 0.94), Color(red: 1, green: 0.78, blue: 0)]),
                    startPoint: point(0.2, 0.4), endPoint: point(0.8, 0.4)),
                style: style)

            var curve = Path()
            curve.move(to: point(0.14, 0.64))
            curve.addQuadCurve(to: point(0.86, 0.64), control: point(0.5, 1.04))
            context.stroke(
                curve,
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.54, green: 0.19, blue: 0.99), Color(red: 0.29, green: 0.8, blue: 0.98)]),
                    startPoint: point(0.14, 0.75), endPoint: point(0.86, 0.75)),
                style: style)
        }
    }
}
