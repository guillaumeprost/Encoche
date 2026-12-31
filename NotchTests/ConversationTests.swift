import Foundation
import Testing

@testable import Encoche

struct ConversationTests {
    /// Archive minimale : l'en-tête de classe, la marque, la longueur, le texte.
    private func body(_ text: String, length: [UInt8]? = nil) -> String {
        let utf8 = Array(text.utf8)
        let bytes =
            Array("streamtyped NSString".utf8) + [0x01, 0x94, 0x84, 0x01, 0x2B] + (length ?? [UInt8(utf8.count)]) + utf8 + [0x86, 0x84]
        return bytes.map { String(format: "%02X", $0) }.joined()
    }

    @Test func readsTheTextOfAnAttributedBody() {
        #expect(MessagesInbox.attributedText(hex: body("Ça va ? 👍")) == "Ça va ? 👍")
        let long = String(repeating: "a", count: 300)
        #expect(MessagesInbox.attributedText(hex: body(long, length: [0x81, 0x2C, 0x01])) == long)
        #expect(MessagesInbox.attributedText(hex: "") == nil)
        #expect(MessagesInbox.attributedText(hex: "00FF") == nil)
    }

    @Test func iMessageGroupNamesItsMembersAndItsAuthor() throws {
        let row: [String?] = [
            "any;+;chat1", "chat1", "", "43", "1000000000", "0", nil, body("Salut\ntous"), "+331", nil, nil, nil, "0", "2", "+331,+332",
        ]
        let names = ["+331": "Léa Martin", "+332": "Paul Durand"]
        let conversation = try #require(MessagesInbox.iMessageConversation(row) { names[$0] ?? $0 })
        #expect(conversation.title == "Léa, Paul")
        #expect(conversation.preview == "Léa : Salut tous")
        #expect(conversation.unread == 2)
        #expect(conversation.date == Date(timeIntervalSinceReferenceDate: 1))
        #expect(conversation.url == nil)
    }

    @Test func iMessagePhotoWithoutTextSaysSo() throws {
        let row: [String?] = [
            "any;-;+331", "+331", nil, "45", "0", "0", "\u{FFFC}", nil, "+331", "/absent.heic", "image/heic", nil, "0", "0", "+331",
        ]
        let conversation = try #require(MessagesInbox.iMessageConversation(row) { $0 })
        #expect(conversation.preview == Conversation.mediaLabel(.photo))
        #expect(conversation.title == "+331")
        #expect(conversation.media == nil)
    }

    @Test func whatsAppConversationCanBeAnsweredOnlyWithANumber() throws {
        func row(_ jid: String) -> [String?] {
            [jid, "\u{200E}Léa", nil, "-1", "10", "0", "Coucou", "0", "Zoé", nil, nil]
        }
        let direct = try #require(MessagesInbox.whatsAppConversation(row("33612345678@s.whatsapp.net")))
        #expect(direct.title == "Léa")
        #expect(direct.preview == "Coucou")
        #expect(direct.unread == 1)
        #expect(direct.reply == .whatsApp(phone: "+33612345678"))
        let group = try #require(MessagesInbox.whatsAppConversation(row("123456@g.us")))
        #expect(group.preview == "Zoé : Coucou")
        #expect(group.reply == nil)
    }

    @Test func messengerConversationsComeFromNotifications() {
        let now = Date()
        func alert(_ title: String, _ minutes: Double, app: String = "local.messenger.mac") -> NotchAlert {
            NotchAlert(
                icon: .app(bundleID: app), source: "Messenger", title: title, body: "Message \(Int(minutes))",
                date: now.addingTimeInterval(-minutes * 60))
        }
        let history = [alert("Léa", 5), alert("Léa", 9), alert("Tom", 20), alert("Mail", 1, app: "com.apple.mail")]
        let conversations = Conversation.messenger(
            history: history, lastActivated: ["local.messenger.mac": now.addingTimeInterval(-600)], now: now)
        #expect(conversations.map(\.title) == ["Léa", "Tom"])
        #expect(conversations.map(\.unread) == [2, 0])
        #expect(conversations.first?.preview == "Message 5")
    }

    @Test func datesGetShorterAsTheyAge() throws {
        let calendar = Calendar.current
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10)))
        let late = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 23)))
        #expect(Conversation.shortDate(now, now: now) == now.formatted(date: .omitted, time: .shortened))
        #expect(Conversation.shortDate(late, now: now) == String(localized: "Hier"))
    }

    private let shared = """
        {"instagram":{"signedIn":true,"conversations":[{"id":"Léa & Tom","title":"Léa & Tom","preview":"Coucou","age":"8 h","date":100,
        "unread":true,"isGroup":true,"avatar":"a.jpg"}]},
        "messenger":{"signedIn":false,"conversations":[]},"autre":{"signedIn":true,"conversations":[]}}
        """

    @Test func readsTheConversationsOfTheCompanionApp() throws {
        let services = SharedInbox.decode(Data(shared.utf8))
        #expect(Set(services.keys) == [.instagram])
        let conversation = try #require(SharedInbox.conversations(services, isRunning: true).first)
        #expect(conversation.service == .instagram)
        #expect(conversation.dateLabel == "8 h")
        #expect(conversation.unread == 1)
        #expect(conversation.avatar.imagePath?.hasSuffix("/avatars/a.jpg") == true)
        // Le « & » du nom ne coupe pas l'adresse.
        #expect(conversation.url?.absoluteString == "encoche-messenger://open?service=instagram&id=L%C3%A9a%20%26%20Tom")
        #expect(SharedInbox.conversations(services, isRunning: false).first?.unread == 0)
    }

    @Test func separatesTheAuthorFromTheMessage() {
        func parts(_ preview: String, group: Bool) -> [String?] {
            let conversation = Conversation(
                id: "1", bundleID: "x", title: "T", preview: preview, date: Date(), avatar: AlertAvatar(name: "T", isGroup: group))
            return [conversation.previewParts.author, conversation.previewParts.text]
        }
        #expect(parts("Léa : Coucou", group: true) == ["Léa", "Coucou"])
        #expect(parts("Lucas: Bien vu", group: true) == ["Lucas", "Bien vu"])
        let messenger = Conversation(
            id: "1", bundleID: "x", title: "T", preview: "Lucas: Bien vu", date: Date(), avatar: AlertAvatar(name: "T"), service: .messenger
        )
        #expect(messenger.previewParts.author == "Lucas")
        #expect(parts("Au menu : pizza", group: false) == [nil, "Au menu : pizza"])
        #expect(parts("Rdv 12:30", group: true) == [nil, "Rdv 12:30"])
        #expect(parts("https://exemple.fr", group: true) == [nil, "https://exemple.fr"])
    }

    @Test func unreadComeFirstThenEverything() {
        func conversation(_ id: String, unread: Int, app: String = "a") -> Conversation {
            Conversation(id: id, bundleID: app, title: id, preview: "", date: Date(), unread: unread, avatar: AlertAvatar(name: id))
        }
        let read = [conversation("1", unread: 0), conversation("2", unread: 0, app: "b")]
        let some = read + [conversation("3", unread: 2)]
        typealias Filter = ConversationList.Filter
        #expect(Filter.effective(nil, in: some) == .unread)
        #expect(Filter.effective(nil, in: read) == .all)
        // Un choix tient, sauf s'il ne montre plus rien.
        #expect(Filter.effective(.all, in: some) == .all)
        #expect(Filter.effective(.unread, in: read) == .all)
        #expect(Filter.effective(.source("b"), in: some) == .source("b"))
        #expect(Filter.effective(.source("c"), in: some) == .all)
    }

    @Test func presenceIsNotAMessage() {
        #expect(SharedInbox.isPresence("Léa Martin est en ligne"))
        #expect(SharedInbox.isPresence("2 en ligne aujourd’hui"))
        #expect(!SharedInbox.isPresence("Tu es en ligne ?"))
        #expect(!SharedInbox.isPresence("Coucou"))
    }

    @Test func ignoresAvatarsOutsideTheSharedFolder() throws {
        let data = Data(shared.replacingOccurrences(of: "a.jpg", with: "../a.jpg").utf8)
        let conversation = try #require(SharedInbox.conversations(SharedInbox.decode(data), isRunning: true).first)
        #expect(conversation.avatar.imagePath == nil)
        #expect(SharedInbox.decode(Data("{".utf8)).isEmpty)
    }
}
