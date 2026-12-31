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
    /// Dans l'onglet : filtres, et lignes plus grandes sur plusieurs colonnes.
    var isWide = false
    /// Filtre choisi à la main ; `nil` : les non lus s'il y en a, sinon tout.
    @State private var chosen: Filter?

    enum Filter: Hashable {
        case all, unread
        case source(String)

        func matches(_ conversation: Conversation) -> Bool {
            switch self {
            case .all: true
            case .unread: conversation.unread > 0
            case .source(let source): conversation.source == source
            }
        }

        /// Le filtre choisi tant qu'il montre quelque chose : une fois tout lu, on revient à « Tous ».
        static func effective(_ chosen: Filter?, in conversations: [Conversation]) -> Filter {
            let filter = chosen ?? .unread
            return conversations.contains(where: filter.matches) ? filter : .all
        }
    }

    var body: some View {
        let conversations = conversations
        Group {
            if alerts.hidesContent {
                placeholder("eye.slash", String(localized: "Masqués pendant le partage d'écran"))
            } else if conversations.isEmpty {
                if inbox.isLoaded { placeholder("message", String(localized: "Aucun message")) } else { Color.clear }
            } else {
                if isWide {
                    VStack(alignment: .leading, spacing: 8) {
                        let filter = Filter.effective(chosen, in: conversations)
                        ConversationFilters(conversations: conversations, filter: filter) { chosen = $0 }
                        wideList(conversations.filter(filter.matches))
                    }
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: 5) { rows(conversations) }
                    }
                    .scrollIndicators(.never)
                }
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
        ForEach(conversations) { ConversationRow(conversation: $0, now: now, large: isWide) }
    }

    private func wideList(_ conversations: [Conversation]) -> some View {
        ScrollView(.vertical) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 8, alignment: .top)], spacing: 6) {
                rows(conversations)
            }
        }
        .scrollIndicators(.never)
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

/// Filtres de l'onglet : toutes, non lues, ou une seule messagerie.
private struct ConversationFilters: View {
    let conversations: [Conversation]
    let filter: ConversationList.Filter
    let select: (ConversationList.Filter) -> Void

    var body: some View {
        let unread = conversations.filter { $0.unread > 0 }.count
        // Une conversation par messagerie, dans un ordre qui ne bouge pas.
        let sources = Dictionary(conversations.map { ($0.source, $0) }, uniquingKeysWith: { first, _ in first })
            .values.sorted { $0.source < $1.source }
        HStack(spacing: 6) {
            // Tout est lu : rien à filtrer.
            if unread > 0 {
                chip(.unread) {
                    HStack(spacing: 5) {
                        Text("Non lus")
                        Text("\(unread)").foregroundStyle(filter == .unread ? .white : .blue).monospacedDigit()
                    }
                }
            }
            chip(.all) { Text("Tous") }
            Spacer(minLength: 0)
            if sources.count > 1 {
                ForEach(sources) { conversation in
                    let source = ConversationList.Filter.source(conversation.source)
                    Button {
                        select(filter == source ? .all : source)
                    } label: {
                        SourceIcon(service: conversation.service, bundleID: conversation.bundleID)
                            .frame(width: 18, height: 18)
                            .padding(4)
                            .background(Circle().fill(.primary.opacity(filter == source ? 0.25 : 0)))
                            .opacity(isDimmed(source) ? 0.4 : 1)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(conversation.sourceName)
                }
            }
        }
        .animation(.snappy, value: filter)
    }

    private func isDimmed(_ source: ConversationList.Filter) -> Bool {
        if case .source = filter { filter != source } else { false }
    }

    private func chip(_ value: ConversationList.Filter, @ViewBuilder label: () -> some View) -> some View {
        Button {
            select(value)
        } label: {
            label()
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(filter == value ? AnyShapeStyle(.white) : AnyShapeStyle(.primary.opacity(0.7)))
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(Capsule().fill(filter == value ? AnyShapeStyle(.blue) : AnyShapeStyle(.primary.opacity(0.1))))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Icône de la messagerie d'une conversation. L'app maison, qui réunit Messenger et Instagram, a sa
/// propre icône : leurs logos la remplacent.
private struct SourceIcon: View {
    var service: SharedInbox.Service?
    let bundleID: String

    var body: some View {
        if service == .instagram {
            Image(.instagramLogo).resizable().accessibilityLabel(Text(verbatim: "Instagram"))
        } else if service == .messenger || SmartStack.messengerApps.contains(bundleID) {
            Image(.messengerLogo).resizable().accessibilityLabel(Text(verbatim: "Messenger"))
        } else {
            AlertIcon(icon: .app(bundleID: bundleID))
        }
    }
}

/// Photo (ou initiales) d'une conversation, avec le logo de sa messagerie.
struct ConversationAvatar: View {
    let avatar: AlertAvatar
    var service: SharedInbox.Service?
    let bundleID: String
    let badgeSize: CGFloat

    var body: some View {
        AvatarView(avatar: avatar)
            .overlay(alignment: .bottomTrailing) {
                SourceIcon(service: service, bundleID: bundleID)
                    .frame(width: badgeSize, height: badgeSize)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .offset(x: badgeSize * 0.2, y: badgeSize * 0.15)
            }
    }
}

/// Aperçu d'un message : dans un groupe, le nom de l'auteur ressort devant.
struct MessagePreview: View {
    let parts: (author: String?, text: String)

    var body: some View {
        if let author = parts.author {
            Text("\(Text(verbatim: author).fontWeight(.semibold)) : \(Text(verbatim: parts.text))")
        } else {
            Text(verbatim: parts.text)
        }
    }
}

/// Nombre de messages non lus.
struct UnreadBadge: View {
    let count: Int
    var size: CGFloat = 10.5

    var body: some View {
        Text("\(count)")
            .font(.system(size: size, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, size * 0.55)
            .padding(.vertical, 1)
            .background(Capsule().fill(.blue))
            .fixedSize()
    }
}

extension View {
    /// Fond d'une ligne de l'Accueil ou de l'onglet Messages, teinté quand elle demande l'attention.
    func rowBackground(tint: Color?, hovering: Bool, radius: CGFloat) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    tint.map { AnyShapeStyle($0.opacity(hovering ? 0.3 : 0.2)) } ?? AnyShapeStyle(.primary.opacity(hovering ? 0.12 : 0.06)))
        )
    }
}

extension Conversation {
    fileprivate var sourceName: String {
        switch service {
        case .instagram: "Instagram"
        case .messenger: "Messenger"
        case nil:
            switch bundleID {
            case WhatsApp.bundleID: "WhatsApp"
            case IMessage.bundleID: "Messages"
            default: "Messenger"
            }
        }
    }
}

/// Une conversation : photo, nom, dernier message et son image. Un clic l'ouvre, la flèche y répond.
private struct ConversationRow: View {
    @Environment(IMessage.self) private var iMessage
    @Environment(WhatsApp.self) private var whatsApp
    @Environment(MessagesInbox.self) private var inbox

    let conversation: Conversation
    let now: Date
    /// Lignes de l'onglet, plus grandes que celles de l'Accueil.
    var large = false
    @State private var hovering = false
    @State private var replying = false

    private var isUnread: Bool { conversation.unread > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: large ? 11 : 9) {
                icon.frame(width: large ? 40 : 34, height: large ? 40 : 34)
                VStack(alignment: .leading, spacing: large ? 2 : 1.5) {
                    HStack(spacing: 4) {
                        Text(conversation.title)
                            .font(.system(size: large ? 13.5 : 12.5, weight: isUnread ? .bold : .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text(conversation.dateLabel ?? Conversation.shortDate(conversation.date, now: now))
                            .font(.system(size: large ? 11 : 10.5, weight: isUnread ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(isUnread ? AnyShapeStyle(.blue) : AnyShapeStyle(.primary.opacity(0.5)))
                            .fixedSize()
                    }
                    HStack(spacing: 4) {
                        if !conversation.preview.isEmpty {
                            MessagePreview(parts: conversation.previewParts)
                                .font(.system(size: large ? 12 : 11.5))
                                .foregroundStyle(.primary.opacity(isUnread ? 0.95 : 0.7))
                                .lineLimit(large ? 2 : 1)
                        }
                        Spacer(minLength: 0)
                        if isUnread {
                            UnreadBadge(count: conversation.unread, size: large ? 11 : 10.5)
                        }
                    }
                }
                if hovering || replying, conversation.reply != nil {
                    Button {
                        replying.toggle()
                    } label: {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                            .font(.system(size: large ? 11 : 10, weight: .bold))
                            .foregroundStyle(.primary.opacity(0.7))
                            .frame(width: large ? 26 : 22, height: large ? 26 : 22)
                            .background(Circle().fill(.primary.opacity(0.1)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Répondre")
                } else if let media = conversation.media {
                    MediaThumbnailView(media: media, size: large ? 38 : 34)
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
        .padding(.horizontal, large ? 9 : 8)
        .padding(.vertical, large ? 6 : 5)
        // Même hauteur avec une ou deux lignes de message : les colonnes restent alignées.
        .frame(minHeight: large ? 62 : nil)
        .rowBackground(tint: isUnread ? .blue : nil, hovering: hovering, radius: large ? 12 : 11)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: open)
        .help("Ouvrir la conversation")
    }

    private var icon: some View {
        ConversationAvatar(
            avatar: conversation.avatar, service: conversation.service, bundleID: conversation.bundleID,
            badgeSize: large ? 17 : 15)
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
