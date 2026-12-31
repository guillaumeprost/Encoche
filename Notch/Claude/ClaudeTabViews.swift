import SwiftUI

extension Color {
    /// Orange Claude.
    static let claude = Color(red: 0.85, green: 0.47, blue: 0.34)
}

// MARK: - Onglet Claude

struct ClaudeTab: View {
    @Environment(ClaudeCodeMonitor.self) private var monitor
    @Environment(ClaudeAsk.self) private var ask
    /// Détail des quotas à la place de la session (clic sur l'anneau ou le compteur).
    @State private var showsQuota = false

    /// Session affichée : celle choisie (pastilles ou champ), sinon la plus urgente.
    private var selectedSession: ClaudeCodeSession? {
        let sessions = monitor.sortedSessions
        if case .session(let id) = ask.target, let chosen = sessions.first(where: { $0.id == id }) { return chosen }
        return sessions.first
    }

    /// Sélecteur des dernières sessions en haut, session choisie à gauche, discussion à droite,
    /// champ sur toute la largeur en bas.
    var body: some View {
        VStack(spacing: 10) {
            if monitor.hooksInstalled, monitor.sessions.count > 1 {
                SessionChips(
                    selectedID: Binding(
                        get: { selectedSession?.id },
                        set: { id in ask.target = id.map { .session($0) } }
                    ))
            }
            if showsQuota {
                ClaudeQuotaPanel { showsQuota = false }
                    .frame(maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                HStack(spacing: 20) {
                    SessionsPanel(session: selectedSession)
                        .frame(width: 290)
                    Rectangle()
                        .fill(.primary.opacity(0.12))
                        .frame(width: 1)
                        .padding(.vertical, 4)
                    switch ClaudeTabField.resolve(ask.target, default: selectedSession, among: monitor.sessions) {
                    case .session(let session): SessionConversation(session: session)
                    case .newConversation: NewConversationHint()
                    case .newSession(let cwd): NewSessionHint(cwd: cwd)
                    case .quickQuestion: AskPanel()
                    }
                }
                // Un fichier déposé ici rejoint le message en cours de la session affichée.
                .claudeDropTarget(selectedSession)
                .transition(.opacity)
            }
            HStack(spacing: 6) {
                @Bindable var ask = ask
                ClaudeTabField(target: $ask.target, defaultSession: selectedSession)
                ClaudeSleepButton()
                ClaudeLiveButton()
                // Tokens consommés et quota hebdomadaire : un clic affiche le détail des quotas.
                Button {
                    showsQuota.toggle()
                } label: {
                    HStack(spacing: 0) {
                        ClaudeUsageLabel()
                            .fixedSize()
                        ClaudeQuotaRing()
                    }
                    .background(Capsule().fill(.primary.opacity(showsQuota ? 0.12 : 0)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(showsQuota ? String(localized: "Revenir à la session") : String(localized: "Voir les quotas"))
            }
        }
        .animation(.snappy(duration: 0.25), value: showsQuota)
        // Choisir une session ou écrire ailleurs ramène la discussion.
        .onChange(of: ask.target) { showsQuota = false }
        .foregroundStyle(.primary)
    }
}

/// Endort le Mac une fois que Claude a tout terminé.
private struct ClaudeSleepButton: View {
    @Environment(ClaudeNight.self) private var night
    @Environment(ClaudeCodeMonitor.self) private var monitor

    var body: some View {
        let on = night.sleepsWhenDone
        LiveLineToggle(
            symbol: "moon.zzz",
            isOn: on,
            tint: .indigo,
            isAvailable: monitor.hooksInstalled,
            help: on ? String(localized: "Ne plus endormir le Mac") : String(localized: "Endormir le Mac quand Claude a tout terminé")
        ) {
            night.sleepsWhenDone.toggle()
        }
    }
}

/// File d'attente d'une session et reprise prévue après la limite.
private struct SessionQueue: View {
    @Environment(ClaudeNight.self) private var night
    let sessionID: String

    var body: some View {
        let prompts = night.prompts(for: sessionID)
        let resume = night.resumes[sessionID]
        if !prompts.isEmpty || resume != nil {
            VStack(alignment: .leading, spacing: 5) {
                if let resume {
                    row(
                        "arrow.clockwise", String(localized: "Reprise \(ClaudeQuota.describe(resume.date))"),
                        help: String(localized: "Annuler la reprise")
                    ) {
                        night.cancelResume(sessionID)
                    }
                }
                ForEach(prompts) { prompt in
                    row("clock", prompt.text, help: String(localized: "Retirer de la file")) { night.remove(prompt) }
                }
                if let hold = night.holds[sessionID], !prompts.isEmpty {
                    HStack(spacing: 8) {
                        Text("En pause : \(hold.label)")
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                        Button("Envoyer quand même") { night.sendNow(sessionID) }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.claude)
                            .fixedSize()
                    }
                    .font(.system(size: 11, weight: .medium))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.07)))
        }
    }

    private func row(_ symbol: String, _ text: String, help: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.claude)
            Text(text)
                .font(.system(size: 11.5))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(0.5)
            }
            .buttonStyle(.plain)
            .help(help)
        }
    }
}

/// Active le direct de Claude Code : ce qu'il fait s'affiche sous l'encoche repliée.
private struct ClaudeLiveButton: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ClaudeCodeMonitor.self) private var monitor

    var body: some View {
        let on = settings.claudeLive
        LiveLineToggle(
            symbol: "text.bubble",
            isOn: on,
            tint: .claude,
            isAvailable: monitor.hooksInstalled,
            help: on
                ? String(localized: "Désactiver le direct de Claude") : String(localized: "Direct : ce que fait Claude, sous l'encoche")
        ) {
            settings.claudeLive.toggle()
        }
    }
}

/// Direct de Claude Code : son action en cours, sous l'encoche repliée.
struct ClaudeLiveLineView: View {
    @Environment(ClaudeCodeMonitor.self) private var monitor

    var body: some View {
        let session = monitor.workingSession
        // Entre la question et le premier outil, Claude n'a pas encore d'action à montrer.
        var detail = session?.detail.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Réfléchit…")
        // Plusieurs sessions au travail : on précise laquelle parle.
        if monitor.workingCount > 1, let session { detail = "\(session.projectName) · \(detail)" }
        return HStack(spacing: 7) {
            Image(systemName: "sparkle")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.claude)
                .symbolEffect(.pulse)
            ZStack {
                Text(detail)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .id(detail)
                    .transition(.blurReplace(.upUp))
            }
            .animation(.smooth(duration: 0.35), value: detail)
            if let start = session?.workStartedAt {
                ClaudeElapsedText(start: start)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Depuis combien de temps Claude travaille (« 3 min »), mis à jour tout seul.
struct ClaudeElapsedText: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            Text(ClaudeCodeSession.elapsed(since: start, now: context.date))
                .contentTransition(.numericText())
        }
    }
}

/// Nouvelle session Claude Code choisie : où elle va s'ouvrir.
private struct NewSessionHint: View {
    let cwd: String

    var body: some View {
        VStack(spacing: 6) {
            ClaudeMascot(mood: .idle)
                .frame(width: 44)
            Text(
                "Ton message démarrera une session Claude Code dans **\(ClaudeCodeSession.projectName(for: cwd))**, dans un nouvel onglet de terminal"
            )
            .font(.system(size: 12))
            .foregroundStyle(.primary.opacity(0.5))
            .multilineTextAlignment(.center)
            Text(cwd)
                .font(.system(size: 10.5))
                .foregroundStyle(.primary.opacity(0.35))
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Nouvelle conversation choisie : ce qui va se passer.
private struct NewConversationHint: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 20))
                .foregroundStyle(Color.claude.opacity(0.7))
            Text("Ton message ouvrira une nouvelle conversation dans l'app Claude")
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Champ Claude (onglet Claude et accueil) : répond à une de tes dernières conversations, en
/// démarre une nouvelle dans l'app Claude, ou pose une question rapide.
struct ClaudeTabField: View {
    @Environment(ClaudeCodeMonitor.self) private var monitor
    @Environment(ClaudeAsk.self) private var ask
    @Environment(NotchViewModel.self) private var vm
    @Environment(ClaudeNight.self) private var night
    @Environment(\.colorScheme) private var colorScheme
    /// Destinataire choisi dans le menu (propre à chaque champ : accueil, onglet Claude).
    @Binding var target: ClaudeAsk.Target?
    /// Session visée quand rien n'a été choisi ; sans session, une nouvelle conversation.
    let defaultSession: ClaudeCodeSession?
    /// Appelé après l'envoi d'une question rapide (l'accueil bascule alors sur l'onglet Claude).
    var onQuickQuestion: () -> Void = {}

    @State private var reply = ""
    @State private var feedback: ClaudeReply.Outcome?
    @State private var sending = false
    @FocusState private var focused: Bool

    /// Destinataire effectif.
    enum Resolved {
        case session(ClaudeCodeSession)
        case newConversation
        case newSession(cwd: String)
        case quickQuestion
    }

    static func resolve(
        _ target: ClaudeAsk.Target?, default session: ClaudeCodeSession?,
        among sessions: [ClaudeCodeSession]
    ) -> Resolved {
        switch target {
        case .session(let id):
            if let chosen = sessions.first(where: { $0.id == id }) { return .session(chosen) }
        case .newConversation: return .newConversation
        case .newSession(let cwd): return .newSession(cwd: cwd)
        case .quickQuestion: return .quickQuestion
        case nil: break
        }
        return session.map { .session($0) } ?? .newConversation
    }

    private var resolved: Resolved { Self.resolve(target, default: defaultSession, among: monitor.sessions) }

    var body: some View {
        @Bindable var ask = ask
        let resolved = resolved
        HStack(spacing: 8) {
            targetMenu(resolved)
            Group {
                switch resolved {
                case .session(let session):
                    field("Répondre à \(session.title ?? session.projectName)…", text: $reply)
                case .newConversation:
                    field("Nouvelle conversation dans Claude…", text: $reply)
                case .newSession(let cwd):
                    field("Que doit faire Claude Code dans \(ClaudeCodeSession.projectName(for: cwd)) ?", text: $reply)
                case .quickQuestion:
                    field("Question rapide à Claude…", text: $ask.question)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .focused($focused)
            .onSubmit(send)
            .onExitCommand { focused = false }

            if let feedback { feedbackLabel(feedback) }

            if case .quickQuestion = resolved, ask.isStreaming {
                Button {
                    ask.cancel()
                } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .help("Arrêter")
            } else if sending {
                ProgressView().controlSize(.small)
            } else if !currentText(resolved).isEmpty {
                if let session = queueable(resolved) {
                    Button {
                        night.enqueue(reply, for: session.id)
                        reply = ""
                        focused = false
                    } label: {
                        Image(systemName: "clock.badge.checkmark")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help("Envoyer quand Claude aura terminé")
                }
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.claude)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: 36)
        .glassEffect(.regular.tint(.primary.opacity(0.08)).interactive(), in: Capsule())
        .animation(.snappy, value: feedback)
        .onChange(of: focused) { vm.holdOpen = focused }
        .onDisappear { vm.holdOpen = false }
    }

    /// Champ au texte indicatif de couleur explicite : sur le verre, celle par défaut peut sortir
    /// sombre sur sombre.
    private func field(_ placeholder: LocalizedStringKey, text: Binding<String>) -> some View {
        let ink = colorScheme == .dark ? Color.white : .black
        return TextField(placeholder, text: text, prompt: Text(placeholder).foregroundStyle(ink.opacity(0.55)))
    }

    /// Dossier d'une nouvelle session, choisi dans le Finder.
    static func chooseFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Démarrer ici")
        panel.message = String(localized: "Dossier où démarrer la session Claude Code")
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    /// Session occupée : la demande peut attendre qu'elle ait fini.
    private func queueable(_ resolved: Resolved) -> ClaudeCodeSession? {
        guard case .session(let session) = resolved else { return nil }
        let busy = session.state == .working || session.state == .waiting || night.resumes[session.id] != nil
        return busy || !night.prompts(for: session.id).isEmpty ? session : nil
    }

    private func currentText(_ resolved: Resolved) -> String {
        if case .quickQuestion = resolved { return ask.question }
        return reply
    }

    /// Choix du destinataire : tes 3 dernières conversations, une nouvelle, ou une question rapide.
    private func targetMenu(_ resolved: Resolved) -> some View {
        Menu {
            let recent = monitor.sortedSessions.prefix(3)
            if !recent.isEmpty {
                Section("Dernières conversations") {
                    ForEach(Array(recent)) { session in
                        Button {
                            target = .session(session.id)
                        } label: {
                            Label(
                                session.title ?? session.projectName,
                                systemImage: session.state == .inactive ? "moon.zzz" : "bubble.left.and.text.bubble.right")
                        }
                    }
                }
            }
            Button {
                target = .newConversation
            } label: {
                Label("Nouvelle conversation dans Claude", systemImage: "square.and.pencil")
            }
            Menu {
                ForEach(monitor.recentProjects.prefix(6), id: \.self) { cwd in
                    Button(ClaudeCodeSession.projectName(for: cwd)) { target = .newSession(cwd: cwd) }
                }
                if !monitor.recentProjects.isEmpty { Divider() }
                Button("Choisir un dossier…") {
                    if let cwd = Self.chooseFolder() { target = .newSession(cwd: cwd) }
                }
            } label: {
                Label("Nouvelle session Claude Code", systemImage: "terminal")
            }
            Divider()
            Button {
                target = .quickQuestion
            } label: {
                Label("Question rapide (réponse dans l'encoche)", systemImage: "sparkle")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: chipSymbol(resolved))
                    .font(.system(size: 11, weight: .semibold))
                Text(chipTitle(resolved))
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 150)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.6)
            }
            .foregroundStyle(Color.claude)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(Color.claude.opacity(0.16)))
        }
        .plainMenu()
        .help("Choisir la conversation")
    }

    private func chipTitle(_ resolved: Resolved) -> String {
        switch resolved {
        case .session(let session): session.title ?? session.projectName
        case .newConversation: String(localized: "Nouvelle conversation")
        case .newSession(let cwd): String(localized: "Session · \(ClaudeCodeSession.projectName(for: cwd))")
        case .quickQuestion: String(localized: "Question rapide")
        }
    }

    private func chipSymbol(_ resolved: Resolved) -> String {
        switch resolved {
        case .session: "arrowshape.turn.up.left.fill"
        case .newConversation: "square.and.pencil"
        case .newSession: "terminal"
        case .quickQuestion: "sparkle"
        }
    }

    @ViewBuilder
    private func feedbackLabel(_ outcome: ClaudeReply.Outcome) -> some View {
        Group {
            switch outcome {
            case .sent(let app):
                Label("Envoyé dans \(app)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .pasted(let app):
                Label("Collé dans \(app) · appuie sur Entrée", systemImage: "doc.on.clipboard.fill").foregroundStyle(.orange)
            case .failed(let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .transition(.opacity)
    }

    private func send() {
        let resolved = resolved
        if case .quickQuestion = resolved {
            guard !ask.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            ask.send()
            onQuickQuestion()
            return
        }
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        focused = false
        Task {
            let outcome: ClaudeReply.Outcome
            if case .session(let session) = resolved {
                outcome = await monitor.reply(text, to: session.id)
            } else if case .newSession(let cwd) = resolved {
                outcome = await monitor.startSession(in: cwd, prompt: text)
                // La session apparaîtra avec ses hooks : on la suivra comme les autres.
                if case .sent = outcome { target = nil }
            } else {
                outcome = await ClaudeReply.startNewConversation(text)
                // La nouvelle conversation devient la plus récente : on y répondra ensuite.
                if case .sent = outcome, target == .newConversation { target = nil }
            }
            sending = false
            feedback = outcome
            if case .failed = outcome {} else { reply = "" }
            try? await Task.sleep(for: .seconds(4))
            if feedback == outcome { feedback = nil }
        }
    }
}

/// Discussion d'une session : ta dernière demande et la réponse de Claude.
private struct SessionConversation: View {
    let session: ClaudeCodeSession

    var body: some View {
        VStack(spacing: 8) {
            conversation
            SessionQueue(sessionID: session.id)
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    if let prompt = session.prompt {
                        HStack {
                            Spacer(minLength: 40)
                            Text(prompt)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.claude.opacity(0.22))
                                )
                                .textSelection(.enabled)
                        }
                    }
                    if let message = session.lastMessage {
                        Text(claudeMarkdown(message))
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.9))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if session.state == .working {
                        HStack(spacing: 8) {
                            ThinkingDots()
                            Text(session.detail ?? String(localized: "Réfléchit…"))
                                .font(.system(size: 12))
                                .foregroundStyle(.primary.opacity(0.5))
                                .lineLimit(1)
                        }
                    } else if session.prompt == nil {
                        Text("Pas encore de message dans cette session")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.45))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 30)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.never)
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: session.lastMessage) { proxy.scrollTo("end", anchor: .bottom) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
