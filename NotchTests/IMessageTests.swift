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

    @Test func directMessage() throws {
        let message = try #require(
            IMessage.message(from: ["titl": "Caroline", "body": "On se voit demain ?"], chat: direct))
        #expect(message.title == "Caroline")
        #expect(message.body == "On se voit demain ?")
        #expect(message.canReply)
        #expect(message.contact == "+33612345678")
    }

    @Test func groupMessageShowsTheGroupAndTheSender() throws {
        let message = try #require(
            IMessage.message(from: ["titl": "Léa", "subt": "Famille", "body": "Je ramène le dessert"], chat: group))
        #expect(message.title == "Famille")
        #expect(message.body == "Léa : Je ramène le dessert")
        #expect(message.bannerTitle == "Léa")
        #expect(message.isGroup)
        #expect(message.contact == nil)
    }

    @Test func unknownChatCannotBeAnswered() throws {
        let message = try #require(IMessage.message(from: ["titl": "Paul", "body": "Salut"], chat: nil))
        #expect(!message.canReply)
        #expect(IMessage.message(from: [:], chat: nil) == nil)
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
}
