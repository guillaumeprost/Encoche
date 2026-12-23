import AppKit
import SwiftUI

/// Onglet Messages : les dernières conversations, sur autant de colonnes que la largeur le permet.
struct MessagesTab: View {
    var body: some View {
        TimelineView(.everyMinute) { ConversationList(now: $0.date, isWide: true) }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Liste des dernières conversations, dans l'onglet Messages et dans celui de l'Accueil.
struct ConversationList: View {
    @Environment(MessagesInbox.self) private var inbox
    @Environment(SmartStackModel.self) private var model
    @Environment(AlertCenter.self) private var alerts

    let now: Date
    var isWide = false

    var body: some View {
        let conversations = conversations
        Group {
            if alerts.hidesContent {
                placeholder("eye.slash", String(localized: "Masqués pendant le partage d'écran"))
            } else if conversations.isEmpty {
                if inbox.isLoaded { placeholder("message", String(localized: "Aucun message")) } else { Color.clear }
            } else {
                ScrollView(.vertical) {
                    if isWide {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 6, alignment: .top)], spacing: 6) {
                            rows(conversations)
                        }
                    } else {
                        VStack(spacing: 3) { rows(conversations) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .animation(.snappy, value: conversations)
        .task {
            // Seulement pendant que la liste est affichée ; sans nouveau message, rien n'est relu.
            while !Task.isCancelled {
                await inbox.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func rows(_ conversations: [Conversation]) -> some View {
        ForEach(conversations) { ConversationRow(conversation: $0, now: now) }
    }

    private var conversations: [Conversation] {
        let social = inbox.social(history: alerts.history, lastActivated: model.lastActivated, now: now)
        return Array((inbox.conversations + social).sorted { $0.date > $1.date }.prefix(MessagesInbox.limit))
    }

    private func placeholder(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 15))
            Text(text).font(.system(size: 11)).multilineTextAlignment(.center)
        }
        .foregroundStyle(.primary.opacity(0.4))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Une conversation : photo, nom, dernier message et son image. Un clic l'ouvre, la flèche y répond.
private struct ConversationRow: View {
    @Environment(IMessage.self) private var iMessage
    @Environment(WhatsApp.self) private var whatsApp
    @Environment(MessagesInbox.self) private var inbox

    let conversation: Conversation
    let now: Date
    @State private var hovering = false
    @State private var replying = false

    private var isUnread: Bool { conversation.unread > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                icon.frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(conversation.title)
                            .font(.system(size: 11.5, weight: isUnread ? .bold : .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(conversation.dateLabel ?? Conversation.shortDate(conversation.date, now: now))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(isUnread ? AnyShapeStyle(.blue) : AnyShapeStyle(.tertiary))
                            .fixedSize()
                    }
                    HStack(spacing: 4) {
                        Text(conversation.preview)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isUnread ? .primary : .secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if isUnread {
                            Text("\(conversation.unread)")
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4.5)
                                .background(Capsule().fill(.blue))
                                .fixedSize()
                        }
                    }
                }
                if hovering || replying, conversation.reply != nil {
                    Button {
                        replying.toggle()
                    } label: {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.primary.opacity(0.6))
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(.primary.opacity(0.1)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Répondre")
                } else if let media = conversation.media {
                    MediaThumbnailView(media: media, size: 30)
                }
            }
            if replying {
                InlineReplyField(placeholder: String(localized: "Répondre à \(conversation.title)…")) { text in
                    await send(text)
                } close: {
                    replying = false
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.primary.opacity(hovering ? 0.1 : 0.05))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .help("Ouvrir la conversation")
    }

    @ViewBuilder
    private var icon: some View {
        if conversation.service == .instagram {
            AvatarView(avatar: conversation.avatar)
                .overlay(alignment: .bottomTrailing) { InstagramBadge().frame(width: 13, height: 13).offset(x: 2.6, y: 2) }
        } else {
            AlertIcon(icon: .app(bundleID: conversation.bundleID), avatar: conversation.avatar, badgeSize: 13)
        }
    }

    private func open() {
        if let url = conversation.url, NSWorkspace.shared.open(url) { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: conversation.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    private func send(_ text: String) async -> Bool {
        let sent =
            switch conversation.reply {
            case .iMessage(let chat): await iMessage.reply(text, to: chat)
            case .whatsApp(let phone): await whatsApp.reply(text, phone: phone) != .failed
            case nil: false
            }
        await inbox.refresh()
        return sent
    }
}

/// Pastille d'Instagram, dont l'app maison porte l'icône de Messenger.
private struct InstagramBadge: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .fill(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .bottomLeading, endPoint: .topTrailing))
            .overlay { Image(systemName: "camera").font(.system(size: 6.5, weight: .bold)).foregroundStyle(.white) }
            .shadow(color: .black.opacity(0.5), radius: 1.5)
            .accessibilityLabel(Text(verbatim: "Instagram"))
    }
}

/// Réponse tapée sous une ligne de l'Accueil : Entrée l'envoie, Échap la ferme.
struct InlineReplyField: View {
    let placeholder: String
    /// Renvoie `false` si rien n'est parti : le texte reste dans le champ.
    let send: (String) async -> Bool
    let close: () -> Void
    @State private var text = ""
    @State private var sending = false
    @State private var failed = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Capsule().fill(.primary.opacity(0.08)))
            .overlay { if failed { Capsule().strokeBorder(.red.opacity(0.7)) } }
            .focused($focused)
            .disabled(sending)
            .onAppear { focused = true }
            .onChange(of: text) { failed = false }
            .onSubmit(submit)
            .onExitCommand(perform: close)
    }

    private func submit() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !sending else { return }
        sending = true
        Task {
            let sent = await send(message)
            sending = false
            failed = !sent
            if sent { close() }
        }
    }
}
