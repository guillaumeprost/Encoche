import Foundation
import Testing

@testable import Encoche

/// File d'attente des notifications de l'encoche (sans enregistrement sur le disque).
@MainActor
struct AlertCenterTests {
    private func alert(_ title: String, app: String? = nil, action: NotchAlert.Action? = nil) -> NotchAlert {
        NotchAlert(
            icon: app.map { .app(bundleID: $0) } ?? .symbol("bell.fill", .gray),
            source: "Test", title: title, body: nil, action: action)
    }

    private func withButton(_ title: String, _ onPress: @escaping @MainActor () -> Void = {}) -> NotchAlert {
        var alert = alert(title)
        alert.buttons = [.init(label: "OK", role: .primary, action: onPress)]
        return alert
    }

    @Test func showsOneAtATimeAndKeepsHistory() {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("A"))
        center.post(alert("B"))
        #expect(center.current?.title == "A")
        #expect(center.history.map(\.title) == ["B", "A"])
        #expect(center.unreadCount == 2)
        center.markAllRead()
        #expect(center.unreadCount == 0)
    }

    @Test func screenSharingHidesTheContentButKeepsTheButtons() {
        let center = AlertCenter(historyURL: nil)
        var message = withButton("Marie")
        message.body = "Le code de la porte est 4521"
        message.avatar = nil
        message.reply = .init(placeholder: "Répondre", send: { _ in .sent })
        center.post(message)
        #expect(center.displayed?.title == "Marie")
        center.hidesContent = true
        #expect(center.displayed?.title == "Notification masquée")
        #expect(center.displayed?.body?.contains("4521") == false)
        #expect(center.displayed?.reply == nil)
        #expect(center.displayed?.buttons.count == 1)
        // L'historique garde le vrai contenu, à lire une fois le partage fini.
        #expect(center.current?.body == "Le code de la porte est 4521")
    }

    @Test func nextAlertShowsAfterTheNotchFolds() async throws {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("A"))
        center.post(alert("B"))
        center.dismiss()
        #expect(center.current == nil)
        try await Task.sleep(for: .milliseconds(600))
        #expect(center.current?.title == "B")
    }

    @Test func requestsSkipHistoryAndJumpTheQueue() async throws {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("A"))
        center.post(alert("B"))
        center.post(withButton("Question"))
        #expect(!center.history.contains { $0.title == "Question" })
        center.dismiss()
        try await Task.sleep(for: .milliseconds(600))
        #expect(center.current?.title == "Question")
    }

    @Test func expiringRequestsStayAnswerableInHistory() {
        let center = AlertCenter(historyURL: nil)
        var answers = 0
        var invitation = withButton("Invitation") { answers += 1 }
        invitation.expires = true
        center.post(invitation)
        #expect(center.current?.isPersistent == false)
        center.dismiss()
        // Partie de l'écran, elle attend encore une réponse dans l'historique ; une seule.
        let button = try! #require(center.history.first?.buttons.first)
        center.press(button)
        #expect(answers == 1)
        #expect(center.history.first?.buttons.isEmpty == true)
    }

    @Test func invitationTextSaysWhoWhenAndWhere() {
        let start = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let text = CalendarController.invitationText(
            organizer: "Léa", start: start, end: start.addingTimeInterval(1800), isAllDay: false, repeats: true,
            location: "Salle 2\nLyon")
        #expect(text.hasPrefix("Invitation de Léa · "))
        #expect(text.hasSuffix("(série) · Salle 2, Lyon"))
        let allDay = CalendarController.invitationText(
            organizer: nil, start: start, end: start, isAllDay: true, repeats: false, location: nil)
        #expect(allDay.hasPrefix("Invitation · "))
        #expect(!allDay.contains("–"))
    }

    @Test func requestsCanBeCycled() {
        let center = AlertCenter(historyURL: nil)
        center.post(withButton("Q1"))
        center.post(withButton("Q2"))
        center.post(withButton("Q3"))
        #expect(center.current?.title == "Q1")
        #expect(center.requestsWaiting == 2)
        // La suivante s'affiche ; celle d'avant attend au bout de la file.
        center.showNextRequest()
        #expect(center.current?.title == "Q2")
        center.showNextRequest()
        center.showNextRequest()
        #expect(center.current?.title == "Q1")
        #expect(center.requestsWaiting == 2)
    }

    @Test func mutedAppsAreDroppedAndRecentDuplicatesRemoved() {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("Relayée", app: "com.anthropic.claudefordesktop"))
        center.post(alert("Autre", app: "com.apple.mail"))
        center.muteRelayedNotifications(from: "com.anthropic.claudefordesktop")
        #expect(center.current == nil)
        #expect(center.history.map(\.title) == ["Autre"])
        center.post(alert("Encore", app: "com.anthropic.claudefordesktop"))
        #expect(center.history.map(\.title) == ["Autre"])
    }

    @Test func dismissByIDRemovesShownOrQueuedAlerts() {
        let center = AlertCenter(historyURL: nil)
        let shown = alert("A")
        let queued = alert("B")
        center.post(shown)
        center.post(queued)
        center.dismiss(alertID: queued.id)
        center.dismiss(alertID: shown.id)
        #expect(center.current == nil)
    }

    @Test func clickRunsTheActionAndCloses() {
        let center = AlertCenter(historyURL: nil)
        var ran = false
        center.post(alert("A", action: .run { ran = true }))
        center.activate()
        #expect(ran)
        #expect(center.current == nil)
    }

    @Test func clickWithoutActionDoesNothing() {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("A"))
        center.activate()
        #expect(center.current?.title == "A")
    }

    @Test func buttonsRunAndClose() {
        let center = AlertCenter(historyURL: nil)
        var pressed = false
        center.post(withButton("Question") { pressed = true })
        let button = try! #require(center.current?.buttons.first)
        center.press(button)
        #expect(pressed)
        #expect(center.current == nil)
    }

    @Test func recentTitlesAndHistoryEditing() {
        let center = AlertCenter(historyURL: nil)
        let a = alert("A")
        center.post(a)
        #expect(center.hasRecent(title: "A"))
        #expect(!center.hasRecent(title: "B"))
        center.removeFromHistory(a)
        #expect(center.history.isEmpty)
        center.post(alert("B"))
        center.clearHistory()
        #expect(center.history.isEmpty)
        #expect(center.unreadCount == 0)
    }

    @Test func silencedAlertsGoToHistoryOnly() {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("Pendant la Concentration"), silently: true)
        #expect(center.current == nil)
        #expect(center.history.map(\.title) == ["Pendant la Concentration"])
        #expect(center.unreadCount == 1)
    }

    @Test func silencedAlertShownWhenMacOSShowsItsBanner() {
        let center = AlertCenter(historyURL: nil)
        center.post(alert("Urgent"), silently: true)
        #expect(!center.presentSilenced(title: "Autre"))
        #expect(center.presentSilenced(title: "Urgent"))
        #expect(center.current?.title == "Urgent")
        // Une seule fois, et sans doublon dans l'historique.
        #expect(!center.presentSilenced(title: "Urgent"))
        #expect(center.history.count == 1)
    }

    @Test func requestsAreNeverSilenced() {
        let center = AlertCenter(historyURL: nil)
        center.post(withButton("Question"), silently: true)
        #expect(center.current?.title == "Question")
    }

    @Test func recentAlertsMatchTitleAndText() {
        let center = AlertCenter(historyURL: nil)
        center.post(NotchAlert(icon: .symbol("bell.fill", .gray), source: "Messages", title: "Marie", body: "Salut"))
        #expect(center.hasRecent(title: "Marie", body: "Salut"))
        #expect(!center.hasRecent(title: "Marie", body: "Tu viens ?"))
        #expect(!center.hasRecent(title: "Marie", body: nil))
    }
}
