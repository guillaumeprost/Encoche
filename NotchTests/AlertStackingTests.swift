import Foundation
import Testing

@testable import Encoche

/// Messages d'une même conversation empilés, et conversations mises en silence.
@MainActor
struct AlertStackingTests {
    private func message(_ body: String, thread: String?) -> NotchAlert {
        var alert = NotchAlert(icon: .app(bundleID: WhatsApp.bundleID), source: "WhatsApp", title: "Caroline", body: body)
        alert.threadKey = thread
        return alert
    }

    @Test func messagesOfTheShownConversationStack() {
        let center = AlertCenter(historyURL: nil)
        center.post(message("Salut", thread: "whatsapp:1"))
        let id = center.current?.id
        center.post(message("Tu es là ?", thread: "whatsapp:1"))
        #expect(center.current?.id == id)
        #expect(center.current?.body == "Tu es là ?")
        #expect(center.current?.stackCount == 2)
        // Chaque message reste dans l'historique.
        #expect(center.history.count == 2)
    }

    @Test func queuedMessagesOfTheSameConversationStack() {
        let center = AlertCenter(historyURL: nil)
        center.post(message("Autre", thread: "whatsapp:2"))
        center.post(message("Un", thread: "whatsapp:1"))
        center.post(message("Deux", thread: "whatsapp:1"))
        #expect(center.current?.body == "Autre")
        center.dismiss(alertID: center.current!.id)
        #expect(center.history.count == 3)
    }

    @Test func messagesWithoutConversationDoNotStack() {
        let center = AlertCenter(historyURL: nil)
        center.post(message("Un", thread: nil))
        center.post(message("Deux", thread: nil))
        #expect(center.current?.body == "Un")
        #expect(center.current?.stackCount == 1)
    }

    @Test func mutedConversationGoesToHistoryOnly() {
        let center = AlertCenter(historyURL: nil)
        center.post(message("Un", thread: "whatsapp:g"))
        center.muteThread("whatsapp:g")
        #expect(center.current == nil)
        center.post(message("Deux", thread: "whatsapp:g"))
        #expect(center.current == nil)
        #expect(center.history.count == 2)
        #expect(center.isThreadMuted("whatsapp:g"))
        #expect(!center.isThreadMuted("whatsapp:autre"))
    }

    @Test func muteExpires() {
        let center = AlertCenter(historyURL: nil)
        center.muteThread("whatsapp:g", for: -1)
        #expect(!center.isThreadMuted("whatsapp:g"))
    }

    /// Deux messages de suite de la même personne dans un groupe : pas un doublon.
    @Test @MainActor func aliasDuplicatesAlsoCompareTheText() {
        let center = AlertCenter(historyURL: nil)
        var alert = NotchAlert(icon: .symbol("bell", .gray), source: "Messages", title: "Famille", body: "Léa : Un")
        alert.aliasTitle = "Léa"
        alert.aliasBody = "Un"
        center.post(alert)
        #expect(center.hasRecent(title: "Léa", body: "Un"))
        #expect(!center.hasRecent(title: "Léa", body: "Deux"))
    }
}
