import Foundation
import Testing

@testable import Encoche

/// Lecture des notifications de WhatsApp, adresse des conversations et boutons d'appel.
struct WhatsAppTests {
    /// Contexte de communication archivé comme dans la base des notifications (extrait).
    private func archive(_ strings: [String]) throws -> Data {
        let plist: [String: Any] = ["$archiver": "NSKeyedArchiver", "$objects": ["$null"] + strings]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    }

    @Test func directMessageKeepsSenderAndPhone() throws {
        let request: [String: Any] = [
            "titl": "\u{200E}Caroline", "body": "Oui parfait", "cate": "message",
            "thre": "45960512345678@lid",
            "uncc": try archive(["45960512345678@lid", "net.whatsapp.WhatsApp", "+33639980012", "Caroline"]),
        ]
        let message = WhatsApp.message(from: request)
        #expect(message.sender == "Caroline")
        #expect(message.phone == "+33639980012")
        #expect(!message.isGroup)
        #expect(message.title == "Caroline")
        #expect(message.body == "Oui parfait")
        #expect(message.canReply)
    }

    @Test func groupMessageShowsTheGroupAndTheSender() {
        let request: [String: Any] = [
            "titl": "Christophe", "subt": "VLOGParty", "body": "\u{200E}On part à 8 h", "cate": "message",
            "thre": "120363123456789012@g.us",
        ]
        let message = WhatsApp.message(from: request)
        #expect(message.isGroup)
        #expect(message.title == "VLOGParty")
        #expect(message.body == "Christophe : On part à 8 h")
        // Pas d'adresse pour ouvrir un groupe : pas de réponse rapide.
        #expect(!message.canReply)
    }

    @Test func incomingCallsAreRecognized() {
        #expect(WhatsApp.isIncomingCall(category: "incoming-voice-call"))
        #expect(WhatsApp.isIncomingCall(category: "incoming-group-video-call"))
        #expect(!WhatsApp.isIncomingCall(category: "missed-call"))
        #expect(!WhatsApp.isIncomingCall(category: "incoming-reaction"))
        #expect(!WhatsApp.isIncomingCall(category: nil))
    }

    @Test func phoneNumbersAreRecognized() {
        #expect(WhatsApp.isPhoneNumber("+33639980012"))
        #expect(WhatsApp.isPhoneNumber("+1 415-555-0100"))
        #expect(!WhatsApp.isPhoneNumber("45960512345678@lid"))
        #expect(!WhatsApp.isPhoneNumber("33639980012"))
        #expect(!WhatsApp.isPhoneNumber("+12"))
    }

    @Test func chatURLKeepsOnlyDigitsAndEncodesTheText() {
        #expect(WhatsApp.chatURL(phone: "+33 6 39 98 00 12")?.absoluteString == "whatsapp://send?phone=33639980012")
        #expect(
            WhatsApp.chatURL(phone: "+33639980012", text: "1+1 & ça ?")?.absoluteString
                == "whatsapp://send?phone=33639980012&text=1%2B1%20%26%20%C3%A7a%20%3F")
        #expect(WhatsApp.chatURL(phone: "+12") == nil)
    }

    @Test func cleaningRemovesDirectionMarks() {
        #expect(WhatsApp.clean("\u{200E}Accepter ") == "Accepter")
        #expect(WhatsApp.sameText("\u{200E}Salut\u{00A0}!", "Salut !"))
        #expect(!WhatsApp.sameText("Brouillon Salut", "Salut"))
    }

    @Test func callButtonsMatchTheirLabels() {
        #expect(WhatsApp.matches("\u{200E}Raccrocher", labels: WhatsApp.leaveLabels))
        #expect(WhatsApp.matches("Terminer l’appel", labels: WhatsApp.leaveLabels))
        #expect(WhatsApp.matches("End call", labels: WhatsApp.leaveLabels))
        #expect(!WhatsApp.matches("Appel vidéo", labels: WhatsApp.cameraLabels))
        #expect(!WhatsApp.matches("", labels: WhatsApp.leaveLabels))
    }

    @Test func bannerActionsIgnoreDirectionMarks() {
        let actions = ["Name:\u{200E}Accepter\nTarget:0x0\nSelector:(null)", "Name:\u{200E}Refuser\nTarget:0x0"]
        #expect(BannerSuppressor.action(in: actions, named: BannerSuppressor.answerNames) == actions[0])
        #expect(BannerSuppressor.action(in: actions, named: BannerSuppressor.declineNames) == actions[1])
        #expect(BannerSuppressor.action(in: ["Name:Fermer"], named: ["Fermer"]) == "Name:Fermer")
        #expect(BannerSuppressor.action(in: ["Name:Fermeture"], named: ["Fermer"]) == nil)
        #expect(BannerSuppressor.isCallApp("WhatsApp"))
        #expect(!BannerSuppressor.isCallApp("Calendrier"))
    }

    // MARK: Bannières

    private let caroline = WhatsApp.Session(
        name: "Caroline", chatID: "45960512345678@lid", phone: "+33639980012",
        recentText: "Salut ! Tu peux passer prendre le colis ?", hasRecent: true)

    @Test func summaryLabelIsRemoved() {
        let content = BannerSuppressor.parse(
            description: "\u{200E}WhatsApp, Caroline, texte",
            texts: [("title", "Caroline"), ("body", "Résumé De Texte Sur Deux Lignes Colis à récupérer")])
        #expect(content == .init(app: "WhatsApp", title: "Caroline", body: "Colis à récupérer", isSummary: true))
        #expect(BannerSuppressor.withoutSummaryLabel("Résumé de la réunion") == nil)
    }

    @Test func summaryIsReplacedByTheRealMessage() {
        let message = WhatsApp.message(
            title: "Caroline", subtitle: nil, body: "Colis à récupérer", isSummary: true, session: caroline)
        #expect(message.text == "Salut ! Tu peux passer prendre le colis ?")
        #expect(message.chatID == caroline.chatID)
        #expect(message.canReply)
        // Message sans texte (photo…) ou conversation inconnue : le résumé reste.
        var silent = caroline
        silent.recentText = nil
        for session in [silent, nil] {
            let kept = WhatsApp.message(title: "Caroline", subtitle: nil, body: "Résumé", isSummary: true, session: session)
            #expect(kept.text == "Résumé")
        }
        // Texte complet : jamais remplacé.
        let full = WhatsApp.message(title: "Caroline", subtitle: nil, body: "Ok", isSummary: false, session: caroline)
        #expect(full.text == "Ok")
    }

    @Test func groupBanners() {
        let family = WhatsApp.Session(
            name: "Famille", chatID: "120363000000000001@g.us", recentText: "On arrive", recentSender: "Léa", hasRecent: true)
        let message = WhatsApp.message(title: "Léa", subtitle: "Famille", body: "On arrive", isSummary: false, session: family)
        #expect(message.title == "Famille")
        #expect(message.body == "Léa : On arrive")
        #expect(!message.canReply)
        let summary = WhatsApp.message(title: "Famille", subtitle: nil, body: "Ils arrivent", isSummary: true, session: family)
        #expect(summary.title == "Famille")
        #expect(summary.body == "Léa : On arrive")
    }

    @Test func homonymsAreNotGuessed() {
        var other = caroline
        other.chatID = "999999999999@lid"
        #expect(WhatsApp.pick([caroline, other]) == nil)
        other.hasRecent = false
        #expect(WhatsApp.pick([caroline, other]) == caroline)
        #expect(WhatsApp.pick([]) == nil)
    }

    @Test func phoneFromJID() {
        #expect(WhatsApp.phone(inJID: "33612345678@s.whatsapp.net") == "+33612345678")
        #expect(WhatsApp.phone(inJID: "45960512345678@lid") == nil)
        #expect(WhatsApp.phone(inJID: nil) == nil)
    }
}
