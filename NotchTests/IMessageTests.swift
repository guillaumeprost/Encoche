import Foundation
import Testing

@testable import Encoche

/// Conversation d'un message de Messages, texte affiché et scripts d'envoi.
struct IMessageTests {
    private let direct = IMessage.Chat(
        guid: "any;-;+33612345678", identifier: "+33612345678", name: nil, isGroup: false,
        sender: "+33612345678", text: "On se voit demain ?")
    private let group = IMessage.Chat(
        guid: "any;+;chat388812345", identifier: "chat388812345", name: "Famille", isGroup: true,
        sender: "+33698765432", text: "Je ramène le dessert, quelqu'un prend le pain ?")

    @Test func picksTheChatByThread() {
        let chat = IMessage.pick([group, direct], thread: "any;-;+33612345678", text: nil)
        #expect(chat == direct)
        #expect(IMessage.pick([group, direct], thread: "chat388812345", text: nil) == group)
    }

    @Test func picksTheChatByText() {
        #expect(IMessage.pick([group, direct], thread: nil, text: "On se voit demain ?") == direct)
        // Notification tronquée.
        #expect(IMessage.pick([direct, group], thread: nil, text: "Je ramène le dessert, quel…") == group)
    }

    @Test func neverGuessesAChat() {
        #expect(IMessage.pick([direct, group], thread: nil, text: "Photo") == nil)
        #expect(IMessage.pick([direct, group], thread: "inconnu", text: nil) == nil)
        // Début trop court pour être sûr.
        #expect(IMessage.pick([direct], thread: nil, text: "On…") == nil)
    }

    @Test func theSenderSettlesTheSameTextFromTwoPeople() {
        var marie = direct
        (marie.guid, marie.identifier, marie.sender) = ("any;-;+33600000001", "+33600000001", "+33600000001")
        let names = { (handle: String) in handle == "+33600000001" ? ["Marie Dupont"] : ["Paul Martin"] }
        func pick(_ sender: String?, _ chats: [IMessage.Chat]) -> IMessage.Chat? {
            IMessage.pick(chats, thread: nil, text: "On se voit demain ?", sender: sender, names: names)
        }
        #expect(pick("Marie", [direct, marie]) == marie)
        #expect(pick("Paul Martin", [direct, marie]) == direct)
        #expect(pick(nil, [direct, marie]) == nil)
        // Un seul message a ce texte, mais Contacts dit qu'il vient de quelqu'un d'autre.
        #expect(pick("Léa", [marie]) == nil)
    }

    @Test func directMessage() throws {
        let message = try #require(
            IMessage.message(title: "Caroline", subtitle: nil, body: "On se voit demain ?", chat: direct))
        #expect(message.title == "Caroline")
        #expect(message.body == "On se voit demain ?")
        #expect(message.canReply)
        #expect(message.contact == "+33612345678")
    }

    @Test func groupMessageShowsTheGroupAndTheSender() throws {
        let message = try #require(
            IMessage.message(title: "Léa", subtitle: "À Famille", body: "Je ramène le dessert", chat: group))
        #expect(message.title == "Famille")
        #expect(message.body == "Léa : Je ramène le dessert")
        #expect(message.bannerTitle == "Léa")
        #expect(message.isGroup)
        #expect(message.contact == nil)
    }

    @Test func unknownChatCannotBeAnswered() throws {
        let message = try #require(IMessage.message(title: "Paul", subtitle: nil, body: "Salut", chat: nil))
        #expect(!message.canReply)
        #expect(IMessage.message(title: nil, subtitle: nil, body: nil, chat: nil) == nil)
    }

    @Test func sendScriptsEscapeText() {
        let script = IMessage.sendScript("Il a dit \"ok\" \\o/", chatID: "any;+;chat1")
        #expect(script.contains(#"send "Il a dit \"ok\" \\o/" to chat id "any;+;chat1""#))
        #expect(IMessage.sendToParticipantScript("Salut", handle: "a@b.fr").contains(#"participant "a@b.fr""#))
    }

    @Test func chatURL() {
        #expect(IMessage.chatURL(contact: "+33612345678")?.absoluteString == "imessage://+33612345678")
        #expect(IMessage.chatURL(contact: "lea@exemple.fr")?.absoluteString == "imessage://lea@exemple.fr")
        #expect(IMessage.chatURL(contact: "") == nil)
    }

    @Test func groupWithoutNameUsesItsMembers() throws {
        var unnamed = group
        unnamed.name = nil
        let message = try #require(
            IMessage.message(title: "Léa", subtitle: "À vous et Paul Durand", body: "Salut", chat: unnamed))
        #expect(message.title == "Vous et Paul Durand")
        #expect(message.body == "Léa : Salut")
        let bare = try #require(IMessage.message(title: "Léa", subtitle: nil, body: "Salut", chat: unnamed))
        #expect(bare.title == "Léa")
        #expect(bare.body == "Salut")
        #expect(bare.sender == "Léa")
    }

    @Test func reactionsFindTheirChat() throws {
        var loved = direct
        loved.text = "Loved “On mange où ce midi, au restaurant …”"
        loved.isReaction = true
        var other = group
        other.text = "Loved “Autre chose”"
        other.isReaction = true
        let body = "Léa Martin a adoré « On mange où ce midi, au restaurant japonais ? »."
        #expect(IMessage.pick([other, loved], thread: nil, text: body) == loved)
        #expect(IMessage.pick([other], thread: nil, text: body) == nil)
        // Un message ordinaire qui cite le même texte n'est pas la réaction.
        loved.isReaction = false
        #expect(IMessage.pick([loved], thread: nil, text: body) == nil)
        let message = try #require(IMessage.message(title: "Léa Martin", subtitle: nil, body: body, chat: direct))
        #expect(message.body == "A adoré « On mange où ce midi, au restaurant japonais ? ».")
    }

    @Test func bannerKeepsTheSubtitle() {
        let content = BannerSuppressor.parse(
            description: "Messages, Léa, À Famille, Salut",
            texts: [("title", "Léa"), ("subtitle", "À Famille"), ("body", "Salut")])
        #expect(content == .init(app: "Messages", title: "Léa", body: "Salut", subtitle: "À Famille"))
    }
}
