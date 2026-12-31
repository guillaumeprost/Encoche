import SwiftUI

/// Contenu de l'encoche quand une notification arrive : icône, titre, texte.
struct AlertBannerView: View {
    @Environment(AlertCenter.self) private var alerts
    let alert: NotchAlert
    /// Entrée en cascade : icône, titre, texte puis boutons.
    @State private var shown = false

    private var hovered: Bool { alerts.isHovered }
    /// Un clic fait quelque chose (ouvre l'app, le lien…).
    private var isClickable: Bool { alert.action != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            content
            if let media = alert.media, media.kind == .voice {
                VoiceNoteRow(media: media, tint: badgeColor)
                    // Aligné sur le texte, à droite de l'avatar.
                    .padding(.leading, (alert.avatar == nil ? 34 : 42) + 11)
                    .entrance(shown, delay: 0.22)
            }
            if let reply = alert.reply, hovered || alerts.isEditing {
                AlertReplyField(alertID: alert.id, reply: reply)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if !alert.buttons.isEmpty {
                let rows = alert.buttonRows
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        HStack(spacing: 6) {
                            if index == rows.count - 1 { nextRequestButton }
                            Spacer(minLength: 0)
                            ForEach(row) { button in
                                AlertButtonView(button: button) { alerts.press(button) }
                            }
                        }
                    }
                }
                .scaleEffect(shown ? 1 : 0.9, anchor: .trailing)
                .entrance(shown, delay: 0.26)
            }
        }
        .onAppear { shown = true }
        .animation(.snappy(duration: 0.22), value: hovered || alerts.isEditing)
    }

    /// D'autres demandes attendent : leur nombre, et de quoi passer à la suivante.
    @ViewBuilder
    private var nextRequestButton: some View {
        if alert.isPersistent, alerts.current?.id == alert.id, alerts.requestsWaiting > 0 {
            Button {
                alerts.showNextRequest()
            } label: {
                HStack(spacing: 3) {
                    Text("+\(alerts.requestsWaiting)")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .heavy))
                }
                .foregroundStyle(.primary.opacity(0.7))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(.primary.opacity(0.1)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(
                alerts.requestsWaiting == 1
                    ? String(localized: "1 autre demande : voir la suivante")
                    : String(localized: "\(alerts.requestsWaiting) autres demandes : voir la suivante"))
        }
    }

    /// Compteur de messages : bleu pour Messages, vert pour WhatsApp.
    private var badgeColor: Color {
        if case .app(IMessage.bundleID) = alert.icon { return .blue }
        return .green
    }

    /// Texte affiché : la transcription d'un vocal, dès qu'elle est prête, à la place de « Message vocal ».
    private var displayedBody: String? {
        guard let media = alert.media, media.kind == .voice,
            let transcript = VoiceNotes.shared.transcript(for: media.url)
        else { return alert.body }
        let quoted = String(localized: "« \(transcript) »", comment: "Transcription d'un message vocal, entre guillemets")
        if let avatar = alert.avatar, avatar.isGroup, let name = avatar.name { return "\(name) : \(quoted)" }
        return quoted
    }

    /// Dans un groupe, le nom de l'expéditeur ressort devant son message.
    private func styled(_ body: String) -> AttributedString {
        var text = AttributedString(body)
        if let avatar = alert.avatar, avatar.isGroup, let name = avatar.name, body.hasPrefix("\(name) : "),
            let range = text.range(of: name)
        {
            text[range].font = .system(size: 11.5, weight: .semibold)
            text[range].foregroundColor = .primary
        }
        return text
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 11) {
            AlertIcon(icon: alert.icon, avatar: alert.avatar)
                .frame(width: alert.avatar == nil ? 34 : 42, height: alert.avatar == nil ? 34 : 42)
                // Messages empilés : des cartes derrière l'icône, et un petit rebond à chaque nouveau.
                .background { StackedCards(count: alert.stackCount, isRound: alert.avatar != nil) }
                .background { if alert.pulses { RingingWaves() } }
                .keyframeAnimator(initialValue: CGFloat(1), trigger: alert.stackCount) { view, scale in
                    view.scaleEffect(scale)
                } keyframes: { _ in
                    SpringKeyframe(1.16, duration: 0.14)
                    SpringKeyframe(1, duration: 0.35, spring: .bouncy)
                }
                // L'icône arrive avec un petit rebond, en se redressant.
                .scaleEffect(shown ? 1 : 0.3)
                .rotationEffect(.degrees(shown ? 0 : -14))
                .blur(radius: shown ? 0 : 4)
                .opacity(shown ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.08), value: shown)
                .overlay(alignment: .topLeading) {
                    if hovered && !alert.isPersistent {
                        // Au survol : fermer sans ouvrir, comme dans le Centre de notifications.
                        Button {
                            alerts.dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7, weight: .heavy))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 16, height: 16)
                                .background(Circle().fill(Color(white: 0.22)))
                                .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Fermer")
                        .offset(x: -6, y: -6)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(alert.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if hovered, alert.canMuteThread, let key = alert.threadKey {
                        Button {
                            alerts.muteThread(key)
                        } label: {
                            Image(systemName: "bell.slash.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.primary.opacity(0.6))
                                .frame(width: 20, height: 18)
                                .background(Capsule().fill(.primary.opacity(0.1)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Faire taire cette conversation pendant 1 h")
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                    if alert.stackCount > 1 {
                        Text("\(alert.stackCount)")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .contentTransition(.numericText(value: Double(alert.stackCount)))
                            .padding(.horizontal, 5)
                            .frame(minWidth: 16, minHeight: 15)
                            .background(Capsule().fill(badgeColor))
                            .help("\(alert.stackCount) messages")
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                    Text(alert.source)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.45))
                        .lineLimit(1)
                }
                .entrance(shown, delay: 0.14)
                if let body = displayedBody, !body.isEmpty {
                    Text(styled(body))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.75))
                        .lineLimit(hovered ? 5 : 2)
                        .fixedSize(horizontal: false, vertical: hovered)
                        // Nouveau message empilé : le texte précédent monte et laisse sa place.
                        .id(alert.stackCount)
                        .transition(.push(from: .bottom))
                        .entrance(shown, delay: 0.2)
                }
            }
            if let media = alert.media, media.kind != .voice {
                MediaThumbnailView(media: media)
                    .scaleEffect(shown ? 1 : 0.6)
                    .opacity(shown ? 1 : 0)
                    .animation(.spring(response: 0.45, dampingFraction: 0.7).delay(0.18), value: shown)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(hovered && isClickable ? 0.08 : 0))
        )
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .animation(.snappy(duration: 0.2), value: hovered)
        .animation(.snappy(duration: 0.3), value: alert.stackCount)
        .onHover { inside in
            guard isClickable else { return }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

extension View {
    /// Glisse depuis l'encoche en sortant du flou.
    fileprivate func entrance(_ shown: Bool, delay: Double) -> some View {
        self
            .blur(radius: shown ? 0 : 5)
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : -8)
            .animation(.smooth(duration: 0.4).delay(delay), value: shown)
    }
}

/// Réponse tapée sous la notification (message WhatsApp…) : Entrée envoie ; les réponses
/// rapides partent d'un clic. Une fois envoyée, une coche « Envoyé » prend la place du texte.
private struct AlertReplyField: View {
    @Environment(AlertCenter.self) private var alerts
    let alertID: UUID
    let reply: NotchAlert.Reply
    @State private var text = ""
    @State private var sending = false
    @State private var outcome: NotchAlert.Reply.Outcome?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            field
            if !reply.suggestions.isEmpty {
                suggestions
                    .opacity(sending || outcome == .sent || outcome == .drafted ? 0.35 : 1)
                    .disabled(sending || outcome != nil && outcome != .failed)
            }
        }
        .animation(.snappy(duration: 0.3), value: outcome)
        .animation(.snappy(duration: 0.2), value: sending)
    }

    private var field: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                if let outcome, outcome != .failed {
                    confirmation(outcome)
                        .transition(.push(from: .bottom))
                } else {
                    TextField(reply.placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($focused)
                        .onSubmit { send(text) }
                        .onExitCommand {
                            focused = false
                            alerts.dismiss()
                        }
                        .disabled(sending)
                        .transition(.push(from: .bottom))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if sending {
                ProgressView().controlSize(.small)
            } else if outcome == .failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .help("Envoi impossible")
            } else if outcome == nil, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button {
                    send(text)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
                .help("Envoyer")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(height: 28)
        .background(Capsule().fill(outcome == .sent ? Color.green.opacity(0.22) : .primary.opacity(0.1)))
        .contentShape(Capsule())
        // Un clic ici place le curseur dans le champ, sans ouvrir la conversation (clic sur la notification).
        .onTapGesture { if outcome == nil || outcome == .failed { focused = true } }
        .onChange(of: focused) { alerts.setEditing(focused) }
        .onChange(of: text) { if outcome == .failed { outcome = nil } }
        .onDisappear { if focused { alerts.setEditing(false) } }
    }

    private func confirmation(_ outcome: NotchAlert.Reply.Outcome) -> some View {
        HStack(spacing: 5) {
            Image(systemName: outcome == .sent ? "checkmark.circle.fill" : "arrow.up.forward.app.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: outcome)
            Text(outcome == .sent ? String(localized: "Envoyé") : String(localized: "Prêt à envoyer dans WhatsApp"))
                .font(.system(size: 12, weight: .semibold))
        }
    }

    /// Réponses rapides : une pastille par réponse, un clic l'envoie.
    private var suggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(reply.suggestions.enumerated()), id: \.offset) { index, suggestion in
                    Button {
                        send(suggestion)
                    } label: {
                        Text(suggestion)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(.primary.opacity(0.1)))
                            .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(SuggestionButtonStyle())
                    .help("Envoyer « \(suggestion) »")
                }
            }
        }
        .scrollClipDisabled()
    }

    private func send(_ value: String) {
        let message = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !sending else { return }
        sending = true
        Task {
            let result = await reply.send(message)
            sending = false
            outcome = result
            guard result != .failed else { return }
            text = ""
            focused = false
            // Le temps de voir la coche, puis la notification s'en va.
            try? await Task.sleep(for: .milliseconds(result == .sent ? 900 : 1400))
            // Seulement la sienne : une autre a pu prendre sa place entre-temps.
            alerts.dismiss(alertID: alertID)
        }
    }
}

/// Pastille de réponse rapide : s'enfonce un peu sous le clic.
private struct SuggestionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Messages empilés : une ou deux cartes (ou disques, derrière un avatar) décalées derrière l'icône.
private struct StackedCards: View {
    let count: Int
    var isRound = false

    var body: some View {
        ZStack {
            ForEach(1..<min(max(count, 1), 3), id: \.self) { depth in
                RoundedRectangle(cornerRadius: isRound ? 21 : 9, style: isRound ? .circular : .continuous)
                    .fill(.primary.opacity(0.22 / Double(depth)))
                    .scaleEffect(1 - 0.12 * Double(depth))
                    .offset(y: 4 * Double(depth))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(.bouncy(duration: 0.4), value: count)
    }
}

/// Appel qui sonne : des ondes vertes s'éloignent de l'icône.
private struct RingingWaves: View {
    @State private var animate = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { index in
                Circle()
                    .stroke(Color.green.opacity(0.7), lineWidth: 1.5)
                    .scaleEffect(animate ? 1.9 : 0.9)
                    .opacity(animate ? 0 : 0.8)
                    .animation(
                        .easeOut(duration: 1.8).repeatForever(autoreverses: false).delay(Double(index) * 0.6),
                        value: animate)
            }
        }
        .onAppear { animate = true }
        .allowsHitTesting(false)
    }
}

/// Bouton d'une notification (aussi dans l'historique).
struct AlertButtonView: View {
    let button: NotchAlert.Button
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(button.label)
                .lineLimit(1)
                .font(.system(size: 11.5, weight: button.role == .primary ? .semibold : .medium))
                .foregroundStyle(button.role == .destructive ? Color.red : button.role == .primary ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassButton(in: Capsule(), tint: button.role == .primary ? .claude : nil)
    }
}

/// Icône d'une notification : celle de l'app, ou un symbole sur une pastille colorée.
struct AlertIcon: View {
    let icon: NotchAlert.Icon
    /// Expéditeur d'un message : son avatar, avec l'icône de l'app en pastille.
    var avatar: AlertAvatar? = nil
    var badgeSize: CGFloat = 18

    var body: some View {
        if let avatar {
            AvatarView(avatar: avatar)
                .overlay(alignment: .bottomTrailing) {
                    appIcon
                        .frame(width: badgeSize, height: badgeSize)
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                        .offset(x: badgeSize * 0.2, y: badgeSize * 0.15)
                }
        } else {
            appIcon
        }
    }

    @ViewBuilder
    private var appIcon: some View {
        switch icon {
        case .app(let bundleID):
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
            } else {
                symbol("bell.fill", .gray)
            }
        case .symbol(let name, let color):
            symbol(name, color)
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(color.gradient)
            .overlay {
                Image(systemName: name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}
