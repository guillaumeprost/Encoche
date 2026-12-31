import EventKit
import Foundation

/// Réponse à une invitation reçue dans Calendrier.
enum InvitationAnswer: Int {
    // Valeurs de `EKParticipantStatus`.
    case accept = 2
    case decline = 3
    case maybe = 4
}

/// Invitations de Calendrier : l'encoche ferme leur bannière macOS (et ses boutons), elle
/// propose donc elle-même Accepter, Peut-être et Refuser.
extension CalendarController {
    static let calendarBundleID = AppPresence.calendar

    /// Notification avec boutons pour l'invitation sans réponse qui porte ce titre.
    /// `nil` s'il n'y en a pas (simple rappel, annulation…) ou si le calendrier n'est pas autorisé.
    func invitationAlert(title: String) -> NotchAlert? {
        guard access == .granted, let event = pendingInvitation(title: title) else { return nil }
        let name = event.title ?? title
        var alert = NotchAlert(
            icon: .app(bundleID: Self.calendarBundleID),
            source: String(localized: "Calendrier", comment: "Nom de l'app Calendrier"),
            title: title,
            body: Self.invitationText(
                organizer: event.organizer?.name
                    ?? event.organizer?.url.absoluteString.replacingOccurrences(of: "mailto:", with: ""),
                start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                repeats: event.hasRecurrenceRules && !event.isDetached, location: event.location),
            action: Self.openAction(itemID: event.calendarItemIdentifier)
        )
        // Le texte diffère de celui de macOS : évite de relayer deux fois la même invitation.
        alert.aliasTitle = title
        // Elle ne bloque pas les autres notifications : la réponse reste possible dans l'historique.
        alert.expires = true
        func button(_ label: String, _ role: NotchAlert.Button.Role, _ answer: InvitationAnswer) -> NotchAlert.Button {
            .init(label: label, role: role) { [weak self] in self?.respond(answer, to: event, name: name) }
        }
        alert.buttons = [
            button(String(localized: "Refuser"), .destructive, .decline),
            button(String(localized: "Peut-être"), .normal, .maybe),
            button(String(localized: "Accepter"), .primary, .accept),
        ]
        return alert
    }

    static func openAction(itemID: String) -> NotchAlert.Action? {
        URL(string: "ical://ekevent/\(itemID)?method=show&options=more").map { .openURL($0) }
    }

    /// Invitation en attente de réponse avec ce titre ; la dernière reçue s'il y en a plusieurs.
    private func pendingInvitation(title: String) -> EKEvent? {
        let now = Date()
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-86_400), end: now.addingTimeInterval(366 * 86_400), calendars: nil)
        let wanted = WhatsApp.clean(title)
        let matches = store.events(matching: predicate).filter { event in
            WhatsApp.clean(event.title ?? "") == wanted
                && event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .pending
        }
        // Occurrences d'une même série : la première suffit (tri stable par date de début).
        return matches.sorted { $0.startDate < $1.startDate }
            .reduce(nil) { best, event in
                guard let best else { return event }
                return (event.creationDate ?? .distantPast) > (best.creationDate ?? .distantPast) ? event : best
            }
    }

    private func respond(_ answer: InvitationAnswer, to event: EKEvent, name: String) {
        // Série : on répond à toute la série, depuis sa première occurrence.
        let isSeries = event.hasRecurrenceRules && !event.isDetached
        let target = isSeries ? event.eventIdentifier.flatMap { store.event(withIdentifier: $0) } ?? event : event
        do {
            try Self.setAnswer(answer, on: target)
            try store.save(target, span: isSeries ? .futureEvents : .thisEvent, commit: true)
            reload()
        } catch {
            target.rollback()
            alerts?.post(
                NotchAlert(
                    icon: .symbol("exclamationmark.triangle.fill", .orange),
                    source: String(localized: "Calendrier", comment: "Nom de l'app Calendrier"),
                    title: String(localized: "Réponse non envoyée"),
                    body: String(localized: "\(name) · Clique pour répondre dans Calendrier."),
                    action: Self.openAction(itemID: event.calendarItemIdentifier)
                ))
        }
    }

    private enum AnswerError: Error { case unavailable }

    /// EventKit ne publie que la lecture du statut de participation ; sa modification, celle
    /// qu'utilise Calendrier, n'est pas documentée : on vérifie qu'elle existe et qu'elle a pris.
    private static func setAnswer(_ answer: InvitationAnswer, on event: EKEvent) throws {
        guard event.refresh(), event.responds(to: NSSelectorFromString("setParticipationStatus:")) else {
            throw AnswerError.unavailable
        }
        event.setValue(answer.rawValue, forKey: "participationStatus")
        guard event.attendees?.first(where: \.isCurrentUser)?.participantStatus.rawValue == answer.rawValue else {
            throw AnswerError.unavailable
        }
    }

    /// « Invitation de Léa · aujourd'hui, 16:30 – 17:00 · Salle 2 »
    nonisolated static func invitationText(
        organizer: String?, start: Date, end: Date, isAllDay: Bool, repeats: Bool, location: String?
    ) -> String {
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .none
        day.doesRelativeDateFormatting = true
        var when = day.string(from: start)
        if !isAllDay {
            let time = Date.FormatStyle(date: .omitted, time: .shortened)
            when += ", \(start.formatted(time)) – \(end.formatted(time))"
        }
        if repeats { when += String(localized: " (série)", comment: "Événement récurrent") }
        let place = location?.replacingOccurrences(of: "\n", with: ", ")
        return [organizer.map { String(localized: "Invitation de \($0)") } ?? String(localized: "Invitation"), when, place]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
