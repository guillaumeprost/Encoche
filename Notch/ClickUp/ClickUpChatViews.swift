import SwiftUI

/// Section Chat de l'onglet ClickUp : mes canaux, puis les messages du canal ouvert.
struct ClickUpChatView: View {
    @Environment(ClickUpChat.self) private var chat

    var body: some View {
        // Un canal s'ouvre par la droite, la liste revient par la gauche.
        ZStack {
            if let channel = chat.selected {
                ClickUpChannelView(channel: channel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                ClickUpChannelList()
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .animation(.snappy, value: chat.selected?.id)
    }
}

private struct ClickUpChannelList: View {
    @Environment(ClickUpChat.self) private var chat

    var body: some View {
        if chat.channels.isEmpty {
            VStack(spacing: 4) {
                if chat.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: chat.error == nil ? "bubble.left.and.bubble.right" : "exclamationmark.triangle")
                        .font(.system(size: 20))
                    Text(chat.error ?? String(localized: "Aucun canal suivi")).font(.system(size: 12))
                    Button("Réessayer") { Task { await chat.refreshChannels() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.clickUp)
                }
            }
            .foregroundStyle(.primary.opacity(0.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TimelineView(.everyMinute) { context in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(chat.channels) { channel in
                            ClickUpChannelRow(channel: channel, now: context.date)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                }
                .scrollIndicators(.never)
                .animation(.snappy, value: chat.channels)
            }
        }
    }
}

private struct ClickUpChannelRow: View {
    @Environment(ClickUpChat.self) private var chat
    let channel: ClickUpChannel
    let now: Date
    @State private var hovering = false

    var body: some View {
        let isNew = chat.hasNew(channel)
        HStack(spacing: 9) {
            Image(systemName: channel.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isNew ? Color.clickUp : .primary.opacity(0.45))
                .frame(width: 18)
            Text(channel.name)
                .font(.system(size: 13.5, weight: isNew ? .semibold : .medium))
                .lineLimit(1)
            Spacer(minLength: 8)
            if let latest = channel.latestActivity {
                Text(latest, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.45))
            }
            if isNew {
                Circle()
                    .fill(Color.clickUp)
                    .frame(width: 7, height: 7)
                    .phaseAnimator([1.0, 1.45]) { dot, scale in
                        dot.scaleEffect(scale).opacity(2 - scale)
                    } animation: { _ in
                        .easeInOut(duration: 0.9)
                    }
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(hovering ? 0.08 : 0))
        )
        .contentShape(Rectangle())
        .onHover { over in withAnimation(.easeOut(duration: 0.12)) { hovering = over } }
        .onTapGesture { withAnimation(.snappy) { chat.open(channel) } }
        .contextMenu {
            Button("Ouvrir dans ClickUp", systemImage: "arrow.up.forward.app") { chat.openInClickUp(channel) }
        }
    }
}

/// Les derniers messages du canal (relus toutes les 10 secondes tant qu'il est affiché) et un champ pour répondre.
private struct ClickUpChannelView: View {
    @Environment(ClickUpChat.self) private var chat
    let channel: ClickUpChannel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy) { chat.close() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Tous les canaux")
                Image(systemName: channel.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.5))
                Text(channel.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    chat.openInClickUp(channel)
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.6))
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Ouvrir dans ClickUp")
            }
            messages
            field
        }
        .task(id: channel.id) {
            while !Task.isCancelled {
                await chat.loadMessages()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    @ViewBuilder
    private var messages: some View {
        if chat.messages.isEmpty {
            Group {
                if let error = chat.error {
                    Text(error).font(.system(size: 12))
                } else if chat.hasLoadedMessages {
                    Text("Aucun message").font(.system(size: 12))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .foregroundStyle(.primary.opacity(0.4))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(chat.messages) { message in
                            ClickUpMessageRow(message: message)
                                .id(message.id)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .scrollIndicators(.never)
                .defaultScrollAnchor(.bottom)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: chat.messages)
                .onChange(of: chat.messages.last?.id) { _, last in
                    guard let last else { return }
                    withAnimation(.snappy) { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }

    private var field: some View {
        @Bindable var chat = chat
        return HStack(spacing: 8) {
            TextField("Message à \(channel.isDirect ? channel.name : "#" + channel.name)…", text: $chat.draft)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($focused)
                .onSubmit { Task { await chat.send() } }
                .onExitCommand { focused = false }
            if chat.isSending {
                ProgressView().controlSize(.small)
            } else if !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    Task { await chat.send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.clickUp)
                }
                .buttonStyle(ClickUpPressStyle())
                .transition(.scale.combined(with: .opacity))
                .help("Envoyer")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(.primary.opacity(focused ? 0.11 : 0.08)))
        .overlay(Capsule().strokeBorder(Color.clickUp.opacity(focused ? 0.5 : 0), lineWidth: 1))
        .animation(.snappy(duration: 0.2), value: focused)
        .animation(.snappy(duration: 0.2), value: chat.draft.isEmpty)
        .animation(.snappy(duration: 0.2), value: chat.isSending)
    }
}

private struct ClickUpMessageRow: View {
    @Environment(ClickUpChat.self) private var chat
    let message: ClickUpMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(chat.authorName(message.authorID))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(chat.isMine(message) ? Color.clickUp : .primary.opacity(0.8))
                if let date = message.date {
                    Text(date, format: .dateTime.hour().minute())
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.4))
                }
                if message.replies > 0 {
                    Label(
                        message.replies == 1 ? String(localized: "1 réponse") : String(localized: "\(message.replies) réponses"),
                        systemImage: "arrowshape.turn.up.left"
                    )
                    .font(.system(size: 10.5))
                    .foregroundStyle(.primary.opacity(0.4))
                }
            }
            Text(Self.markdown(message.text))
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Le gras, l'italique et les liens du message ; le texte brut si ce n'est pas du Markdown.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
