import AppKit
import EventKit
import Observation
import SwiftUI

struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let itemID: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
    /// Lien de visio trouvé dans l'événement (Meet, Zoom, Teams…).
    var meetingURL: URL?
}

/// Trouve un lien de visio dans un événement : son URL, son lieu ou ses notes.
enum MeetingLink {
    private static let hosts = [
        "meet.google.com", "zoom.us", "teams.microsoft.com", "teams.live.com",
        "webex.com", "whereby.com", "facetime.apple.com",
    ]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func find(in event: EKEvent) -> URL? {
        if let url = event.url, isMeeting(url) { return url }
        for text in [event.location, event.notes].compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector?.matches(in: text, range: range) ?? [] {
                if let url = match.url, isMeeting(url) { return url }
            }
        }
        return nil
    }

    private static func isMeeting(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

/// Lit les événements des calendriers du Mac (iCloud, Google, Exchange… tout ce que
/// l'app Calendrier connaît) via EventKit, et se met à jour quand ils changent.
@Observable
@MainActor
final class CalendarController {
    enum Access { case notDetermined, granted, denied }

    /// Nombre de jours affichés dans le bandeau, à partir d'hier.
    static let stripLength = 7

    private(set) var access: Access
    private(set) var selectedDay: Date
    private(set) var events: [CalendarEvent] = []
    /// Prochaine réunion qui commence dans moins de 10 minutes (activité en direct).
    private(set) var upcomingMeeting: CalendarEvent?
    static let countdownWindow: TimeInterval = 10 * 60
    /// Réunion en cours (commencée, pas finie), de préférence celle qui a un lien de visio.
    private(set) var currentMeeting: CalendarEvent?
    /// Prochaine réunion juste après celle en cours (un quart d'heure au plus après sa fin).
    private(set) var followingMeeting: CalendarEvent?
    /// Prochain événement (avec horaire) de l'heure qui vient, pour la pile de l'Accueil.
    private(set) var nextMeeting: CalendarEvent?
    /// Prévenir de la fin de la réunion : seulement pendant une visio.
    @ObservationIgnored var isInCall: (@MainActor () -> Bool)?
    static let endWarning: TimeInterval = 5 * 60

    /// Premier jour du mois affiché dans l'onglet Calendrier.
    private(set) var displayedMonth: Date

    /// Base EventKit partagée avec les rappels.
    let store: EKEventStore
    /// Pour les rappels de réunion dans l'encoche.
    @ObservationIgnored var alerts: AlertCenter?
    /// Préparer une réunion avec Claude (bouton du rappel d'une minute avant).
    @ObservationIgnored var onPrepare: (@MainActor (ClaudePrompts.Meeting) -> Void)?
    @ObservationIgnored private var startsByDay: [Date: [Date]] = [:]
    @ObservationIgnored private var remindedIDs: Set<String> = []
    @ObservationIgnored private var reminderTimer: Timer?
    @ObservationIgnored private var countdownEnd: Task<Void, Never>?
    private let calendar = Calendar.current

    init(store: EKEventStore) {
        self.store = store
        selectedDay = Calendar.current.startOfDay(for: Date())
        displayedMonth = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .notDetermined: access = .notDetermined
        default: access = .denied
        }

        let center = NotificationCenter.default
        center.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectToday() }
        }

        reload()
    }

    var stripDays: [Date] {
        let today = calendar.startOfDay(for: Date())
        return (-1..<(Self.stripLength - 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    /// Grille du mois affiché : 6 semaines complètes, à partir du premier jour de la semaine.
    var monthGridDays: [Date] {
        let weekday = calendar.component(.weekday, from: displayedMonth)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        guard let start = calendar.date(byAdding: .day, value: -offset, to: displayedMonth) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func showMonth(offset: Int) {
        guard let month = calendar.date(byAdding: .month, value: offset, to: displayedMonth) else { return }
        displayedMonth = month
        reload()
    }

    // MARK: - Actions

    func requestAccess() {
        Task {
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            access = granted ? .granted : .denied
            reload()
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func select(_ day: Date) {
        selectedDay = calendar.startOfDay(for: day)
        // Jour d'un autre mois (cliqué en bordure de grille) : on y passe.
        if !calendar.isDate(selectedDay, equalTo: displayedMonth, toGranularity: .month) {
            displayedMonth = calendar.dateInterval(of: .month, for: selectedDay)?.start ?? displayedMonth
        }
        reload()
    }

    func selectToday() { select(Date()) }

    // MARK: - Rappels de réunion

    /// Vérifie toutes les 20 s s'il faut prévenir d'un événement qui commence dans la minute.
    func startMeetingReminders() {
        reminderTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkUpcomingMeetings() }
        }
        checkUpcomingMeetings()
    }

    private func checkUpcomingMeetings() {
        guard access == .granted else { return }
        let now = Date()
        updateUpcomingMeeting(now: now)
        updateCurrentMeeting(now: now)
        updateNextMeeting(now: now)
        checkMeetingEnd(now: now)
        // Commence dans la minute (ou vient de commencer, si l'app était occupée).
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-60), end: now.addingTimeInterval(75), calendars: nil
        )
        for event in store.events(matching: predicate) where !event.isAllDay {
            let start = event.startDate.timeIntervalSince(now)
            guard start <= 70, start > -60 else { continue }
            let key = "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)"
            guard !remindedIDs.contains(key) else { continue }
            remindedIDs.insert(key)
            postReminder(for: event, startsIn: start)
        }
    }

    private func updateNextMeeting(now: Date) {
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(3600), calendars: nil)
        let next = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.startDate > now }
            .min { $0.startDate < $1.startDate }
            .map(Self.makeEvent)
        if next != nextMeeting { nextMeeting = next }
    }

    /// Événement (avec horaire) qui commence dans les 10 prochaines minutes.
    private func updateUpcomingMeeting(now: Date) {
        let predicate = store.predicateForEvents(
            withStart: now, end: now.addingTimeInterval(Self.countdownWindow), calendars: nil
        )
        let next = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.startDate > now && $0.startDate <= now.addingTimeInterval(Self.countdownWindow) }
            .min { $0.startDate < $1.startDate }
        let meeting = next.map(Self.makeEvent)
        if meeting?.id != upcomingMeeting?.id { upcomingMeeting = meeting }
        // Le compte à rebours s'arrête au début de la réunion.
        if let start = meeting?.start {
            countdownEnd?.cancel()
            countdownEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(start.timeIntervalSinceNow, 0) + 1))
                guard !Task.isCancelled, let self else { return }
                self.updateUpcomingMeeting(now: Date())
            }
        }
    }

    /// Relit la réunion en cours (au début d'une visio, sans attendre la vérification régulière).
    func refreshCurrentMeeting() {
        guard access == .granted else { return }
        updateCurrentMeeting(now: Date())
    }

    private func updateCurrentMeeting(now: Date) {
        let predicate = store.predicateForEvents(
            withStart: now.addingTimeInterval(-12 * 3600), end: now.addingTimeInterval(3600), calendars: nil)
        let events = store.events(matching: predicate).filter { !$0.isAllDay }
        let current = Self.pickCurrent(
            events.filter { $0.startDate <= now && $0.endDate > now }
                .map { (start: $0.startDate, hasLink: MeetingLink.find(in: $0) != nil, event: $0) }
        )
        let meeting = current.map(Self.makeEvent)
        if meeting != currentMeeting { currentMeeting = meeting }
        let following = meeting.flatMap { meeting in
            events.filter {
                $0.calendarItemIdentifier != meeting.itemID && $0.startDate >= meeting.end.addingTimeInterval(-60)
                    && $0.startDate <= meeting.end.addingTimeInterval(15 * 60)
            }
            .min { $0.startDate < $1.startDate }
            .map(Self.makeEvent)
        }
        if following != followingMeeting { followingMeeting = following }
    }

    /// Parmi les événements en cours : d'abord ceux qui ont un lien de visio, puis le plus récent.
    nonisolated static func pickCurrent<T>(_ candidates: [(start: Date, hasLink: Bool, event: T)]) -> T? {
        candidates.max { a, b in
            if a.hasLink != b.hasLink { return !a.hasLink }
            return a.start < b.start
        }?.event
    }

    /// Pendant une visio, prévient 5 minutes avant la fin de la réunion (et de la suivante).
    private func checkMeetingEnd(now: Date) {
        guard let meeting = currentMeeting, isInCall?() == true else { return }
        let remaining = meeting.end.timeIntervalSince(now)
        guard remaining > 30, remaining <= Self.endWarning + 10 else { return }
        let key = "end-\(meeting.id)"
        guard !remindedIDs.contains(key) else { return }
        remindedIDs.insert(key)
        let minutes = max(Int((remaining / 60).rounded()), 1)
        var body = meeting.title
        if let next = followingMeeting {
            body += String(localized: " · Ensuite : \(next.title) à \(next.start.formatted(date: .omitted, time: .shortened))")
        }
        alerts?.post(
            NotchAlert(
                icon: .symbol("hourglass", .orange),
                source: String(localized: "Calendrier", comment: "Nom de l'app Calendrier"),
                title: String(localized: "Fin dans \(minutes) min"),
                body: body
            ))
    }

    private func postReminder(for event: EKEvent, startsIn seconds: TimeInterval) {
        let title = event.title?.isEmpty == false ? event.title! : String(localized: "Événement")
        let when = seconds > 5 ? String(localized: "Commence dans 1 min") : String(localized: "Commence maintenant")
        let itemID = event.calendarItemIdentifier
        let openEvent: NotchAlert.Action = .openURL(URL(string: "ical://ekevent/\(itemID)?method=show&options=more")!)

        var alert = NotchAlert(
            icon: .symbol("calendar", .red),
            source: String(localized: "Calendrier", comment: "Nom de l'app Calendrier"),
            title: title,
            body: [when, event.location].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            action: openEvent
        )
        var buttons: [NotchAlert.Button] = []
        if let onPrepare {
            let meeting = Self.meeting(from: event)
            buttons.append(.init(label: String(localized: "Préparer"), role: .normal) { onPrepare(meeting) })
        }
        if let url = MeetingLink.find(in: event) {
            // Avec un lien de visio : la notification attend une réponse.
            buttons.insert(.init(label: String(localized: "Ignorer"), role: .normal) {}, at: 0)
            buttons.append(.init(label: String(localized: "Rejoindre"), role: .primary) { NSWorkspace.shared.open(url) })
        }
        // Sans visio, « Préparer » seul ne doit pas garder la notification affichée.
        if buttons.count > 1 { alert.buttons = buttons }
        alerts?.post(alert)
    }

    /// Détails d'un événement pour Claude : lieu, description et participants.
    func meetingDetails(for event: CalendarEvent) -> ClaudePrompts.Meeting? {
        guard access == .granted else { return nil }
        let predicate = store.predicateForEvents(withStart: event.start, end: event.end, calendars: nil)
        guard let match = store.events(matching: predicate).first(where: { $0.calendarItemIdentifier == event.itemID })
        else { return nil }
        return Self.meeting(from: match)
    }

    /// Événements avec horaire d'une journée, pour le briefing du matin.
    func meetings(on day: Date) -> [ClaudePrompts.Meeting] {
        guard access == .granted else { return [] }
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
            .map(Self.meeting(from:))
    }

    /// Débuts de ces événements, gardés jusqu'au prochain changement du calendrier : l'Accueil les
    /// demande à chaque rendu.
    func meetingStarts(on day: Date) -> [Date] {
        let key = calendar.startOfDay(for: day)
        if let starts = startsByDay[key] { return starts }
        let starts = meetings(on: day).map(\.start)
        startsByDay = startsByDay.filter { $0.key >= calendar.startOfDay(for: Date()) }
        startsByDay[key] = starts
        return starts
    }

    private static func meeting(from event: EKEvent) -> ClaudePrompts.Meeting {
        ClaudePrompts.Meeting(
            title: event.title?.isEmpty == false ? event.title! : String(localized: "Sans titre"),
            start: event.startDate,
            end: event.endDate,
            location: event.location,
            notes: event.notes,
            attendees: (event.attendees ?? []).compactMap { $0.name ?? $0.url.absoluteString.replacingOccurrences(of: "mailto:", with: "") }
        )
    }

    func open(_ event: CalendarEvent) {
        if let url = URL(string: "ical://ekevent/\(event.itemID)?method=show&options=more") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func makeEvent(_ event: EKEvent) -> CalendarEvent {
        CalendarEvent(
            id: "\(event.eventIdentifier ?? UUID().uuidString)-\(event.startDate.timeIntervalSince1970)",
            itemID: event.calendarItemIdentifier,
            title: event.title?.isEmpty == false ? event.title : String(localized: "Sans titre"),
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            color: Color(nsColor: event.calendar.color ?? .systemBlue),
            meetingURL: MeetingLink.find(in: event)
        )
    }

    // MARK: - Chargement

    func reload() {
        startsByDay = [:]
        guard access == .granted, let dayEnd = calendar.date(byAdding: .day, value: 1, to: selectedDay) else {
            events = []
            return
        }
        let all = store.events(matching: store.predicateForEvents(withStart: selectedDay, end: dayEnd, calendars: nil))

        events =
            all
            .filter { $0.startDate < dayEnd && $0.endDate > selectedDay }
            .sorted { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                return a.startDate < b.startDate
            }
            .map(Self.makeEvent)
    }
}
