import AppKit
import Observation
import Security
import SwiftUI

/// Tâche ClickUp qui m'est assignée : en retard, pour aujourd'hui, ou en cours.
struct ClickUpTask: Identifiable, Equatable {
    let id: String
    let name: String
    var status: String
    /// Type du statut chez ClickUp : « open » (à faire), « custom » (en cours), « done », « closed ».
    var statusType: String
    var statusColor: Color
    /// Échéance ; sans heure quand la tâche est pour la journée.
    var due: Date?
    var hasTime: Bool
    /// 1 urgente, 2 haute, 3 normale, 4 basse.
    let priority: Int?
    let listID: String
    let listName: String
    /// Dernière modification (commentaire, statut, champ…), pour la section Activité.
    var updated: Date? = nil
    /// Espace de travail de la tâche (pour le suivi du temps).
    var teamID: String = ""
    var isCompleted = false
    /// Statut d'avant la coche, rendu si on la décoche.
    var statusBeforeCompletion: String?

    var isInProgress: Bool { statusType == "custom" }

    /// Échéance un jour passé : rangée dans le groupe « En retard ».
    func isLate(now: Date) -> Bool {
        guard let due else { return false }
        return due < Calendar.current.startOfDay(for: now)
    }

    /// En retard : un jour passé, ou une heure passée aujourd'hui.
    func isOverdue(now: Date) -> Bool {
        guard let due, !isCompleted else { return false }
        return hasTime ? due < now : due < Calendar.current.startOfDay(for: now)
    }

    var priorityColor: Color? {
        switch priority {
        case 1: .red
        case 2: .orange
        default: nil
        }
    }
}

/// Un statut intermédiaire (type « custom ») de mes tâches, proposé dans le choix des statuts « en cours ».
struct ClickUpStatus: Identifiable, Hashable {
    let name: String
    let color: Color
    var id: String { name.lowercased() }
}

/// Liste ClickUp où créer une tâche.
struct ClickUpList: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    /// Espace (et dossier) de la liste, pour s'y retrouver dans le menu.
    let path: String
}

/// Un statut d'une liste, proposé au clic droit pour changer celui d'une tâche.
struct ClickUpListStatus: Identifiable, Hashable, Codable {
    let name: String
    /// « open », « custom », « done » ou « closed ».
    let type: String
    /// « #rrggbb ».
    let hex: String?
    var color: Color { Color(hex: hex) ?? .gray }
    var id: String { name.lowercased() }
    var isDone: Bool { type == "done" || type == "closed" }
}

/// Un commentaire d'une de mes tâches, montré dans la section Activité.
struct ClickUpComment: Identifiable, Equatable {
    let id: String
    let text: String
    let author: String
    let authorID: Int?
    let date: Date?
    /// Le commentaire me mentionne (@moi).
    var mentionsMe = false
}

/// Le chrono ClickUp en cours (lancé depuis l'encoche ou dans ClickUp).
struct ClickUpTracking: Equatable {
    let taskID: String
    let taskName: String
    let teamID: String
    let start: Date
    /// Lancé avec un Pomodoro : il s'arrête avec lui.
    var withTimer = false
}

/// Message passager en haut de l'onglet : une action refusée par ClickUp, ou une confirmation.
struct ClickUpNotice: Equatable {
    let text: String
    let isError: Bool
}

/// Sous-tâches proposées par Claude pour découper une tâche.
struct ClickUpBreakdown: Equatable {
    enum Phase: Equatable {
        case loading, ready, creating
        case failed(String)
    }
    let task: ClickUpTask
    var phase: Phase = .loading
    var items: [String] = []
    var selected: Set<Int> = []
}

/// Mes tâches ClickUp, via l'API publique et un jeton personnel gardé dans le Trousseau.
/// Tout n'est actif que pendant que l'app ClickUp est ouverte, sauf si on le veut tout le temps.
@Observable
@MainActor
final class ClickUpController {
    enum State: Equatable {
        case noToken, loading, ready
        case failed(String)
    }

    nonisolated static let bundleID = "com.clickup.desktop-app"

    private(set) var isAppRunning = false
    private(set) var state: State
    private(set) var tasks: [ClickUpTask] = []
    /// Mes tâches les plus récemment modifiées (7 derniers jours), plus récentes d'abord.
    private(set) var recentTasks: [ClickUpTask] = []

    /// Section affichée dans l'onglet.
    enum Section: String, CaseIterable, Identifiable {
        case todo, activity, chat, notifications
        var id: String { rawValue }
        var label: String {
            switch self {
            case .todo: String(localized: "À faire")
            case .activity: String(localized: "Activité")
            case .chat: String(localized: "Chat")
            case .notifications: String(localized: "Notifs", comment: "Section des notifications ClickUp (abrégé)")
            }
        }
    }

    /// L'onglet reste actif même quand l'app ClickUp est fermée.
    var worksWithoutApp: Bool = UserDefaults.standard.bool(forKey: "clickUpWorksWithoutApp") {
        didSet {
            UserDefaults.standard.set(worksWithoutApp, forKey: "clickUpWorksWithoutApp")
            activityChanged()
        }
    }

    /// Message passager (erreur ou confirmation) en haut de l'onglet.
    private(set) var notice: ClickUpNotice?
    @ObservationIgnored private var noticeGeneration = 0

    /// Statuts de chaque liste de mes tâches, pour en changer au clic droit.
    private(set) var statusesByList: [String: [ClickUpListStatus]] = [:]
    /// Dernier commentaire (7 derniers jours) de mes tâches récentes, par tâche.
    private(set) var latestComments: [String: ClickUpComment] = [:]
    /// Date de modification de la tâche quand ses commentaires ont été lus : relus seulement si elle a changé.
    @ObservationIgnored private var commentsReadAt: [String: Date] = [:]
    /// Chrono ClickUp en cours.
    private(set) var tracking: ClickUpTracking?
    /// Chrono arrêté par la pause du Pomodoro, repris avec lui.
    @ObservationIgnored private var pausedTracking: ClickUpTracking?
    @ObservationIgnored private var trackingQueue: Task<Void, Never>?
    /// Tâche tout juste créée ou déplacée, surlignée un instant.
    private(set) var highlightedTaskID: String?
    @ObservationIgnored private var highlightGeneration = 0
    /// Tâche dont on choisit la nouvelle échéance (date et heure précises).
    var schedulingTask: ClickUpTask?
    /// Sous-tâches proposées par Claude.
    var breakdown: ClickUpBreakdown?
    /// Membres de mes espaces de travail (identifiant → nom), pour le chat.
    private(set) var members: [Int: String] = [:]

    /// Pour les Pomodoros lancés sur une tâche, et les demandes à Claude.
    @ObservationIgnored weak var timer: TimerController?
    @ObservationIgnored weak var ask: ClaudeAsk?
    @ObservationIgnored weak var claudeCode: ClaudeCodeMonitor?

    /// Statuts intermédiaires vus dans mes tâches, pour choisir ceux qui comptent comme « en cours ».
    private(set) var customStatuses: [ClickUpStatus] = []
    /// Statuts (en minuscules) dont les tâches sans échéance s'affichent ; `nil` : tous les
    /// statuts intermédiaires, faute de choix (ClickUp ne distingue pas « à faire » d'« en cours »).
    private(set) var activeStatuses: Set<String>? =
        (UserDefaults.standard.array(forKey: "clickUpActiveStatuses") as? [String]).map(Set.init)
    {
        didSet { UserDefaults.standard.set(activeStatuses.map { Array($0).sorted() }, forKey: "clickUpActiveStatuses") }
    }
    /// Toutes mes tâches ouvertes de la dernière lecture, avant le tri du jour.
    @ObservationIgnored private var openTasks: [ClickUpTask] = []

    /// Groupe « En retard » déplié dans l'onglet.
    var showsLateTasks: Bool = UserDefaults.standard.bool(forKey: "clickUpShowsLateTasks") {
        didSet { UserDefaults.standard.set(showsLateTasks, forKey: "clickUpShowsLateTasks") }
    }

    /// Nouvelle échéance proposée au clic droit.
    enum Postponement: CaseIterable, Identifiable {
        case today, tomorrow, nextMonday, none
        var id: Self { self }
        var label: String {
            switch self {
            case .today: String(localized: "Aujourd'hui")
            case .tomorrow: String(localized: "Demain")
            case .nextMonday: String(localized: "Lundi prochain")
            case .none: String(localized: "Retirer l'échéance")
            }
        }
        var symbol: String {
            switch self {
            case .today: "star"
            case .tomorrow: "sunrise"
            case .nextMonday: "calendar.badge.clock"
            case .none: "calendar.badge.minus"
            }
        }
    }

    var section: Section = UserDefaults.standard.string(forKey: "clickUpSection").flatMap(Section.init) ?? .todo {
        didSet { UserDefaults.standard.set(section.rawValue, forKey: "clickUpSection") }
    }
    /// Nom du compte relié, affiché dans les réglages.
    private(set) var userName: String?

    /// Listes de mes espaces de travail, chargées à la première création de tâche.
    private(set) var lists: [ClickUpList] = []
    /// Liste où créer les tâches tapées dans l'encoche.
    var targetList: ClickUpList? = ClickUpController.savedTargetList() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(targetList), forKey: "clickUpTargetList") }
    }
    private(set) var isCreating = false
    @ObservationIgnored private var loadingLists = false
    /// L'Accueil demande d'ouvrir l'onglet le champ prêt à taper.
    var wantsNewTaskFocus = false

    /// Appelé quand l'app ClickUp se ferme (pour quitter son onglet).
    @ObservationIgnored var onAppQuit: () -> Void = {}
    /// Pour les rappels d'échéance.
    @ObservationIgnored var alerts: AlertCenter?
    @ObservationIgnored var dueAlertsEnabled: () -> Bool = { true }
    /// Rappels déjà donnés (tâche + échéance), pour ne pas les répéter.
    @ObservationIgnored private var alertedKeys: Set<String> = []
    @ObservationIgnored private var dueTimer: Timer?

    @ObservationIgnored private var token: String?
    @ObservationIgnored private(set) var userID: Int?
    @ObservationIgnored private(set) var teamIDs: [String] = []
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var refreshing = false
    /// Début de la dernière relecture.
    @ObservationIgnored private var lastRefresh: Date?
    /// Délai minimum entre deux relectures déclenchées en quittant ClickUp.
    nonisolated static let minimumRefreshInterval: TimeInterval = 15

    /// Ce qui change rarement (compte, listes, statuts, noms du chat), gardé d'un lancement à l'autre.
    @ObservationIgnored private var cache = ClickUpCache.load()

    init() {
        // Le Trousseau peut demander l'autorisation (nouvelle compilation…) et attendre la
        // réponse : lu hors du fil principal, pour ne pas bloquer toute l'app en attendant.
        state = .loading
        Task { [weak self] in
            let saved = await ClickUpKeychain.read()
            self?.tokenLoaded(saved)
        }
        isAppRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.bundleID else { return }
                let launched = name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated { self?.setAppRunning(launched) }
            }
        }
        // En quittant ClickUp, on a sans doute changé des tâches : on relit.
        center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) {
            [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == Self.bundleID else { return }
            // Les allers-retours rapides avec ClickUp ne relisent pas à chaque fois.
            MainActor.assumeIsolated { self?.refresh(unlessWithin: Self.minimumRefreshInterval) }
        }
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tasks.removeAll(where: \.isCompleted)
                self?.refresh()
            }
        }
        if isActive { startRefreshing() }
    }

    private func tokenLoaded(_ saved: String?) {
        // Un jeton saisi entre-temps garde la priorité.
        guard token == nil else { return }
        token = saved
        state = saved == nil ? .noToken : .loading
        if saved != nil, isActive { refresh() }
    }

    var hasToken: Bool { token != nil }
    /// L'onglet et la colonne de l'Accueil s'affichent pendant que ClickUp est ouverte (ou tout
    /// le temps, au choix).
    var isActive: Bool { isAppRunning || worksWithoutApp }
    /// L'app ClickUp est installée (sinon on ouvre le site).
    var isAppInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) != nil }
    var pendingCount: Int { tasks.filter { !$0.isCompleted }.count }

    // MARK: - Jeton

    /// Enregistre le jeton (« pk_… ») et vérifie qu'il marche.
    func setToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            if !(await ClickUpKeychain.save(trimmed)) { NSLog("[Encoche] ClickUp token save failed") }
        }
        token = trimmed
        resetAccount()
        state = .loading
        refresh()
    }

    func removeToken() {
        Task { await ClickUpKeychain.delete() }
        token = nil
        resetAccount()
        tasks = []
        tracking = nil
        state = .noToken
    }

    private func resetAccount() {
        cache = ClickUpCache()
        ClickUpCache.clear()
        lists = []
        recentTasks = []
        userID = nil
        userName = nil
        teamIDs = []
        members = [:]
        statusesByList = [:]
        latestComments = [:]
        commentsReadAt = [:]
    }

    func openTokenPage() {
        if let url = URL(string: "https://app.clickup.com/settings/apps") { NSWorkspace.shared.open(url) }
    }

    // MARK: - App

    private func setAppRunning(_ running: Bool) {
        guard running != isAppRunning else { return }
        isAppRunning = running
        activityChanged()
    }

    /// L'app s'ouvre ou se ferme, ou le réglage « sans l'app » change.
    private func activityChanged() {
        if isActive {
            if refreshTimer == nil { startRefreshing() }
        } else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            dueTimer?.invalidate()
            dueTimer = nil
            onAppQuit()
        }
    }

    private func startRefreshing() {
        refresh()
        refreshTimer?.invalidate()
        // Peu souvent : la liste est surtout relue à l'ouverture de l'encoche.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        dueTimer?.invalidate()
        dueTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDueTasks() }
        }
    }

    func openApp() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) {
            NSWorkspace.shared.open(app)
        } else if let url = URL(string: "https://app.clickup.com") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Ouvre la tâche dans l'app ClickUp (lien « clickup://t/… »), ou sur le site sans l'app.
    func open(_ task: ClickUpTask) {
        open(taskID: task.id)
    }

    func open(taskID: String) {
        let link = isAppInstalled ? "clickup://t/\(taskID)" : "https://app.clickup.com/t/\(taskID)"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Messages

    /// Affiche un message quelques secondes en haut de l'onglet.
    func show(_ text: String, isError: Bool = false) {
        notice = ClickUpNotice(text: text, isError: isError)
        noticeGeneration += 1
        let generation = noticeGeneration
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 7 : 4))
            guard let self, self.noticeGeneration == generation else { return }
            self.notice = nil
        }
    }

    func dismissNotice() { notice = nil }

    /// Surligne la tâche un instant (créée, reportée, changée de statut).
    func highlight(_ id: String) {
        highlightedTaskID = id
        highlightGeneration += 1
        let generation = highlightGeneration
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, self.highlightGeneration == generation else { return }
            self.highlightedTaskID = nil
        }
    }

    /// Une action refusée : on le dit, avec la raison donnée par ClickUp.
    func report(_ action: String, _ error: Error) {
        NSLog("[Encoche] ClickUp \(action) failed: \(error.localizedDescription)")
        show(String(localized: "\(action) : \(Self.describe(error))", comment: "Action refusée : raison"), isError: true)
    }

    nonisolated static func describe(_ error: Error) -> String {
        switch error as? ClickUpError {
        case .unauthorized: return String(localized: "jeton refusé par ClickUp")
        case .noDoneStatus: return String(localized: "la liste n'a pas de statut « terminé »")
        case .api(let message): return message
        case nil:
            let code = (error as? URLError)?.code
            return code == .notConnectedToInternet || code == .networkConnectionLost
                ? String(localized: "hors ligne") : String(localized: "ClickUp injoignable")
        }
    }

    // MARK: - Lecture

    /// L'encoche s'ouvre : on relit, sauf si c'est tout frais.
    func notchOpened() {
        refresh(unlessWithin: Self.minimumRefreshInterval)
    }

    /// Relit mes tâches ; avec `interval`, seulement si la dernière relecture est plus ancienne.
    func refresh(unlessWithin interval: TimeInterval = 0) {
        guard isActive, token != nil, !refreshing else { return }
        guard Self.shouldRefresh(lastRefresh: lastRefresh, now: Date(), minimumInterval: interval) else { return }
        lastRefresh = Date()
        refreshing = true
        Task {
            defer { refreshing = false }
            do {
                try await loadAccountIfNeeded()
                var list: [ClickUpTask] = []
                var recent: [ClickUpTask] = []
                var current: ClickUpTracking?
                for team in teamIDs {
                    list += try await fetchTasks(team: team)
                    recent += try await fetchRecentTasks(team: team)
                    if current == nil { current = try? await fetchCurrentTracking(team: team) }
                }
                apply(list)
                let mostRecent = Self.mostRecent(recent)
                if mostRecent != recentTasks { recentTasks = mostRecent }
                syncTracking(current)
                state = .ready
                await loadStatuses(lists: Set(tasks.map(\.listID)))
                await loadComments(for: Array(mostRecent.prefix(10)))
            } catch ClickUpError.unauthorized {
                state = .failed(String(localized: "Jeton refusé par ClickUp"))
            } catch {
                // Hors ligne un instant : on garde la liste affichée.
                if tasks.isEmpty { state = .failed(String(localized: "ClickUp injoignable")) }
                NSLog("[Encoche] ClickUp refresh failed: \(error.localizedDescription)")
            }
        }
    }

    private func loadAccountIfNeeded() async throws {
        if userID == nil || teamIDs.isEmpty, let account = cache.freshAccount() {
            userID = account.userID
            userName = account.userName
            teamIDs = account.teamIDs
            members = account.members
        }
        let before = (userID, teamIDs)
        if userID == nil {
            let json = try await request("user")
            let user = json["user"] as? [String: Any]
            userID = user?["id"] as? Int
            userName = user?["username"] as? String ?? user?["email"] as? String
        }
        if teamIDs.isEmpty {
            let json = try await request("team")
            let teams = json["teams"] as? [[String: Any]] ?? []
            teamIDs = teams.compactMap { $0["id"] as? String }
            members = Self.makeMembers(teams)
        }
        if let userID, before.0 == nil || before.1.isEmpty {
            cache.account = .init(
                value: .init(userID: userID, userName: userName, teamIDs: teamIDs, members: members), savedAt: Date())
            cache.save()
        }
    }

    /// Mes tâches ouvertes, triées par échéance ; on garde celles du jour, en retard ou en cours.
    private func fetchTasks(team: String) async throws -> [ClickUpTask] {
        guard let userID else { return [] }
        var result: [ClickUpTask] = []
        // Trois pages de 100 suffisent largement pour ce qui est du jour.
        for page in 0..<3 {
            let json = try await request(
                "team/\(team)/task",
                query: [
                    URLQueryItem(name: "assignees[]", value: String(userID)),
                    URLQueryItem(name: "subtasks", value: "true"),
                    URLQueryItem(name: "include_closed", value: "false"),
                    URLQueryItem(name: "order_by", value: "due_date"),
                    URLQueryItem(name: "reverse", value: "true"),
                    URLQueryItem(name: "page", value: String(page)),
                ])
            let tasks = json["tasks"] as? [[String: Any]] ?? []
            result += tasks.compactMap(Self.makeTask)
            if tasks.count < 100 || json["last_page"] as? Bool == true { break }
        }
        return result
    }

    /// Mes tâches modifiées ces 7 derniers jours (terminées comprises), plus récentes d'abord.
    private func fetchRecentTasks(team: String) async throws -> [ClickUpTask] {
        guard let userID else { return [] }
        let since = Int64(Date().addingTimeInterval(-7 * 86_400).timeIntervalSince1970 * 1000)
        let json = try await request(
            "team/\(team)/task",
            query: [
                URLQueryItem(name: "assignees[]", value: String(userID)),
                URLQueryItem(name: "subtasks", value: "true"),
                URLQueryItem(name: "include_closed", value: "true"),
                URLQueryItem(name: "order_by", value: "updated"),
                URLQueryItem(name: "date_updated_gt", value: String(since)),
                URLQueryItem(name: "page", value: "0"),
            ])
        return (json["tasks"] as? [[String: Any]] ?? []).compactMap(Self.makeTask)
    }

    nonisolated static func shouldRefresh(lastRefresh: Date?, now: Date, minimumInterval: TimeInterval) -> Bool {
        guard let lastRefresh else { return true }
        return now.timeIntervalSince(lastRefresh) >= minimumInterval
    }

    // MARK: - Statuts « en cours »

    func isActiveStatus(_ status: ClickUpStatus) -> Bool {
        activeStatuses?.contains(status.id) ?? true
    }

    /// Coche ou décoche un statut ; le premier choix part de tous les statuts cochés.
    func toggleActiveStatus(_ status: ClickUpStatus) {
        var active = activeStatuses ?? Set(customStatuses.map(\.id))
        if active.contains(status.id) { active.remove(status.id) } else { active.insert(status.id) }
        activeStatuses = active
        apply(openTasks)
    }

    /// Revient à tous les statuts intermédiaires.
    func resetActiveStatuses() {
        activeStatuses = nil
        apply(openTasks)
    }

    /// Les statuts intermédiaires distincts, les plus fréquents d'abord.
    nonisolated static func customStatuses(in tasks: [ClickUpTask]) -> [ClickUpStatus] {
        var counts: [String: (status: ClickUpStatus, count: Int)] = [:]
        for task in tasks where task.isInProgress && !task.status.isEmpty {
            let status = ClickUpStatus(name: task.status, color: task.statusColor)
            counts[status.id, default: (status, 0)].count += 1
        }
        return counts.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.status.name < $1.status.name }
            .map(\.status)
    }

    nonisolated static func mostRecent(_ tasks: [ClickUpTask], limit: Int = 20) -> [ClickUpTask] {
        Array(tasks.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) }.prefix(limit))
    }

    /// Garde mes tâches ouvertes et en tire celles du jour, en retard ou en cours.
    private func apply(_ all: [ClickUpTask]) {
        openTasks = all
        let statuses = Self.customStatuses(in: all)
        if statuses != customStatuses { customStatuses = statuses }
        let now = Date()
        let list = all.filter { Self.isRelevant($0, now: now, activeStatuses: activeStatuses) }
        // Les tâches cochées depuis l'encoche restent visibles, barrées.
        let checked = tasks.filter { old in old.isCompleted && !list.contains { $0.id == old.id } }
        let today = Calendar.current.startOfDay(for: Date())
        let merged = (list + checked).sorted { Self.order($0, $1, today: today) }
        if merged != tasks { tasks = merged }
        checkDueTasks()
    }

    // MARK: - Création

    private static func savedTargetList() -> ClickUpList? {
        UserDefaults.standard.data(forKey: "clickUpTargetList").flatMap { try? JSONDecoder().decode(ClickUpList.self, from: $0) }
    }

    /// Charge les listes de tous mes espaces (gardées un jour) ; `force` les relit chez ClickUp.
    func loadListsIfNeeded(force: Bool = false) {
        guard token != nil, !loadingLists, force || lists.isEmpty else { return }
        if !force, let cached = cache.freshLists() {
            lists = cached
            return
        }
        loadingLists = true
        Task {
            defer { loadingLists = false }
            do {
                try await loadAccountIfNeeded()
                var found: [ClickUpList] = []
                for team in teamIDs { found += try await fetchLists(team: team) }
                lists = found
                cache.lists = .init(value: found, savedAt: Date())
                cache.save()
                if force { show(found.count == 1 ? String(localized: "1 liste") : String(localized: "\(found.count) listes")) }
                // Liste choisie supprimée depuis : on l'oublie.
                if let target = targetList, !found.isEmpty, !found.contains(where: { $0.id == target.id }) {
                    targetList = nil
                }
            } catch {
                report(String(localized: "Listes non lues"), error)
            }
        }
    }

    private func fetchLists(team: String) async throws -> [ClickUpList] {
        let archived = [URLQueryItem(name: "archived", value: "false")]
        let spaces = try await request("team/\(team)/space", query: archived)["spaces"] as? [[String: Any]] ?? []
        var result: [ClickUpList] = []
        for space in spaces {
            guard let spaceID = space["id"] as? String else { continue }
            let spaceName = space["name"] as? String ?? ""
            let folderless = try await request("space/\(spaceID)/list", query: archived)["lists"] as? [[String: Any]] ?? []
            result += Self.makeLists(folderless, path: spaceName)
            let folders = try await request("space/\(spaceID)/folder", query: archived)["folders"] as? [[String: Any]] ?? []
            for folder in folders {
                let path = [spaceName, folder["name"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " › ")
                result += Self.makeLists(folder["lists"] as? [[String: Any]] ?? [], path: path)
            }
        }
        return result
    }

    nonisolated static func makeLists(_ json: [[String: Any]], path: String) -> [ClickUpList] {
        json.compactMap { list in
            guard let id = list["id"] as? String, let name = list["name"] as? String else { return nil }
            return ClickUpList(id: id, name: name, path: path)
        }
    }

    /// Crée la tâche tapée, assignée à moi : date, heure, priorité et liste lues dans le texte
    /// (pour aujourd'hui, dans la liste choisie, sans précision).
    /// Rend `false` si elle n'a pas pu être créée (le texte reste alors dans le champ).
    func createTask(from text: String) async -> Bool {
        let draft = ClickUpQuickAdd.parse(text, now: Date(), lists: lists)
        guard !draft.name.isEmpty, !isCreating else { return false }
        if let unknown = draft.unknownList {
            show(
                String(localized: "Aucune liste ne s'appelle « \(unknown) » (nouvelle liste ? Actualise-les dans le menu des listes)"),
                isError: true)
            return false
        }
        guard let list = draft.list ?? targetList else {
            show(String(localized: "Choisis une liste à gauche du champ, ou tape « #liste »"), isError: true)
            return false
        }
        isCreating = true
        defer { isCreating = false }
        do {
            try await loadAccountIfNeeded()
            var body: [String: Any] = ["name": draft.name, "due_date_time": draft.hasTime]
            if let due = draft.due { body["due_date"] = Int64(due.timeIntervalSince1970 * 1000) }
            if let priority = draft.priority { body["priority"] = priority }
            if let userID { body["assignees"] = [userID] }
            let json = try await request("list/\(list.id)/task", method: "POST", body: body)
            if let task = Self.makeTask(json) {
                if let index = openTasks.firstIndex(where: { $0.id == task.id }) {
                    openTasks[index] = task
                } else {
                    openTasks.append(task)
                }
                replaceLocally(task)
                highlight(task.id)
                // Pas pour aujourd'hui : elle ne s'affiche pas, on confirme qu'elle existe.
                if !tasks.contains(where: { $0.id == task.id }) {
                    show(String(localized: "Créée · \(draft.summary(now: Date()))"))
                }
            }
            return true
        } catch {
            report(String(localized: "Tâche non créée"), error)
            return false
        }
    }

    /// Aujourd'hui à midi (en millisecondes) : la même journée quel que soit le fuseau de l'équipe.
    nonisolated static func todayDueDate(now: Date = Date()) -> Int64 {
        let noon = dueDate(for: .today, now: now) ?? now
        return Int64(noon.timeIntervalSince1970 * 1000)
    }

    // MARK: - Rappels d'échéance

    /// Prévient quelques minutes avant l'heure d'une tâche.
    nonisolated static let dueAlertLead: TimeInterval = 5 * 60

    private func checkDueTasks() {
        guard dueAlertsEnabled(), let alerts else { return }
        for task in Self.tasksDueSoon(tasks, now: Date(), alreadyAlerted: alertedKeys) {
            alertedKeys.insert(Self.alertKey(task))
            postDueAlert(task, alerts: alerts)
        }
    }

    nonisolated static func alertKey(_ task: ClickUpTask) -> String {
        "\(task.id)-\(task.due?.timeIntervalSince1970 ?? 0)"
    }

    /// Tâches à l'heure dans moins de 5 minutes (ou tout juste passée), pas encore rappelées.
    nonisolated static func tasksDueSoon(_ tasks: [ClickUpTask], now: Date, alreadyAlerted: Set<String>)
        -> [ClickUpTask]
    {
        tasks.filter { task in
            guard task.hasTime, !task.isCompleted, let due = task.due else { return false }
            let remaining = due.timeIntervalSince(now)
            return remaining <= dueAlertLead && remaining > -60 && !alreadyAlerted.contains(alertKey(task))
        }
    }

    private func postDueAlert(_ task: ClickUpTask, alerts: AlertCenter) {
        let minutes = Int(((task.due?.timeIntervalSinceNow ?? 0) / 60).rounded())
        let when = minutes > 0 ? String(localized: "Échéance dans \(minutes) min") : String(localized: "Échéance maintenant")
        var alert = NotchAlert(
            icon: .app(bundleID: Self.bundleID),
            source: "ClickUp",
            title: task.name,
            body: [when, task.listName].filter { !$0.isEmpty }.joined(separator: " · "),
            action: .run { [weak self] in self?.open(task) }
        )
        alert.buttons = [
            .init(label: String(localized: "Ouvrir"), role: .normal) { [weak self] in self?.open(task) },
            .init(label: String(localized: "Terminée", comment: "Bouton : marquer la tâche comme terminée"), role: .primary) {
                [weak self] in
                guard let self, let current = self.tasks.first(where: { $0.id == task.id }), !current.isCompleted
                else { return }
                self.toggle(current)
            },
        ]
        alerts.post(alert)
    }

    // MARK: - Coche

    /// Passe la tâche au statut « terminé » de sa liste (ou lui rend son statut d'avant).
    func toggle(_ task: ClickUpTask) {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let completing = !task.isCompleted
        tasks[index].isCompleted = completing
        if completing { tasks[index].statusBeforeCompletion = task.status }
        Task {
            do {
                let status: String
                if completing {
                    status = try await doneStatus(list: task.listID)
                } else {
                    status = task.statusBeforeCompletion ?? task.status
                }
                _ = try await request("task/\(task.id)", method: "PUT", body: ["status": status])
                if completing, tracking?.taskID == task.id { stopTracking() }
            } catch {
                if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index].isCompleted = !completing }
                forgetStatuses(task.listID)
                report(completing ? String(localized: "Tâche non terminée") : String(localized: "Statut non rendu"), error)
            }
        }
    }

    // MARK: - Statut

    /// Statuts de la liste de la tâche (vides tant qu'ils ne sont pas chargés).
    func statuses(for task: ClickUpTask) -> [ClickUpListStatus] {
        statusesByList[task.listID] ?? []
    }

    /// Passe la tâche à un autre statut de sa liste. Un statut « terminé » la coche (elle reste
    /// visible, barrée) ; rétablie si ClickUp refuse.
    func setStatus(_ task: ClickUpTask, to status: ClickUpListStatus) {
        guard status.name != task.status else { return }
        var updated = task
        updated.status = status.name
        updated.statusType = status.type
        updated.statusColor = status.color
        updated.isCompleted = status.isDone
        updated.statusBeforeCompletion = status.isDone ? task.status : nil
        if let index = openTasks.firstIndex(where: { $0.id == task.id }) { openTasks[index] = updated }
        replaceLocally(updated)
        highlight(task.id)
        Task {
            do {
                _ = try await request("task/\(task.id)", method: "PUT", body: ["status": status.name])
                if status.isDone, tracking?.taskID == task.id { stopTracking() }
            } catch {
                if let index = openTasks.firstIndex(where: { $0.id == task.id }) { openTasks[index] = task }
                replaceLocally(task)
                forgetStatuses(task.listID)
                report(String(localized: "Statut non changé"), error)
            }
        }
    }

    /// Met la tâche à jour dans la liste affichée : elle en sort si elle n'est plus du jour.
    private func replaceLocally(_ task: ClickUpTask) {
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        var list = tasks.filter { $0.id != task.id }
        if task.isCompleted || Self.isRelevant(task, now: now, activeStatuses: activeStatuses) { list.append(task) }
        tasks = list.sorted { Self.order($0, $1, today: today) }
    }

    /// Lit les statuts des listes pas encore connues (gardés un jour).
    private func loadStatuses(lists: Set<String>) async {
        for list in lists where !list.isEmpty && statusesByList[list] == nil {
            _ = try? await listStatuses(list)
        }
    }

    /// Les statuts d'une liste : ceux déjà lus, ceux du cache, sinon chez ClickUp.
    private func listStatuses(_ list: String) async throws -> [ClickUpListStatus] {
        if let known = statusesByList[list] { return known }
        if let cached = cache.freshStatuses(list: list) {
            statusesByList[list] = cached
            return cached
        }
        let json = try await request("list/\(list)")
        let statuses = Self.makeStatuses(json["statuses"] as? [[String: Any]] ?? [])
        statusesByList[list] = statuses
        cache.statuses[list] = .init(value: statuses, savedAt: Date())
        cache.save()
        return statuses
    }

    /// Statuts peut-être changés dans ClickUp (refus) : relus à la prochaine occasion.
    private func forgetStatuses(_ list: String) {
        statusesByList[list] = nil
        cache.statuses[list] = nil
        cache.save()
    }

    // MARK: - Report

    /// Change l'échéance (pour la journée, sans heure).
    func postpone(_ task: ClickUpTask, to postponement: Postponement) {
        reschedule(task, to: Self.dueDate(for: postponement, now: Date()), hasTime: false)
    }

    /// Change l'échéance, avec ou sans heure ; la tâche quitte la liste si elle n'est plus du jour.
    /// Rétablie si ClickUp refuse.
    func reschedule(_ task: ClickUpTask, to due: Date?, hasTime: Bool) {
        var moved = task
        moved.due = due
        moved.hasTime = due != nil && hasTime
        if let open = openTasks.firstIndex(where: { $0.id == task.id }) { openTasks[open] = moved }
        replaceLocally(moved)
        highlight(task.id)
        let dueValue: Any = due.map { Int64($0.timeIntervalSince1970 * 1000) } ?? NSNull()
        Task {
            do {
                _ = try await request(
                    "task/\(task.id)", method: "PUT", body: ["due_date": dueValue, "due_date_time": moved.hasTime])
                if !tasks.contains(where: { $0.id == task.id }), let due {
                    let draft = ClickUpDraft(
                        name: task.name, due: due, hasTime: moved.hasTime, priority: nil, list: nil, unknownList: nil,
                        hasOptions: true)
                    show(String(localized: "Reportée · \(draft.summary(now: Date()))"))
                }
            } catch {
                if let open = openTasks.firstIndex(where: { $0.id == task.id }) { openTasks[open] = task }
                replaceLocally(task)
                report(String(localized: "Échéance non changée"), error)
            }
        }
    }

    /// Midi du jour visé (la même journée quel que soit le fuseau de l'équipe) ; `nil` sans échéance.
    nonisolated static func dueDate(for postponement: Postponement, now: Date) -> Date? {
        let calendar = Calendar.current
        let day: Date?
        switch postponement {
        case .today: day = now
        case .tomorrow: day = calendar.date(byAdding: .day, value: 1, to: now)
        case .nextMonday:
            day = calendar.nextDate(
                after: now, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)
        case .none: return nil
        }
        return day.flatMap { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: $0) }
    }

    /// Les tâches d'un jour passé d'un côté, celles du jour et en cours de l'autre.
    nonisolated static func split(_ tasks: [ClickUpTask], now: Date) -> (late: [ClickUpTask], current: [ClickUpTask]) {
        (tasks.filter { $0.isLate(now: now) }, tasks.filter { !$0.isLate(now: now) })
    }

    private func doneStatus(list: String) async throws -> String {
        let statuses = try await listStatuses(list)
        guard let status = statuses.first(where: { $0.type == "closed" }) ?? statuses.first(where: { $0.type == "done" })
        else { throw ClickUpError.noDoneStatus }
        return status.name
    }

    // MARK: - Noms du chat

    /// Nom gardé d'un message privé (ses participants).
    func cachedChatName(_ channel: String) -> String? {
        cache.freshChatName(channel: channel)
    }

    func cacheChatName(_ name: String, for channel: String) {
        cache.chatNames[channel] = .init(value: name, savedAt: Date())
        cache.save()
    }

    // MARK: - Suivi du temps

    /// Lance le chrono ClickUp sur la tâche (celui en cours s'arrête).
    func startTracking(_ task: ClickUpTask, withTimer: Bool = false) {
        let team = task.teamID.isEmpty ? (teamIDs.first ?? "") : task.teamID
        guard !team.isEmpty else { return }
        let previous = tracking
        let new = ClickUpTracking(taskID: task.id, taskName: task.name, teamID: team, start: Date(), withTimer: withTimer)
        tracking = new
        pausedTracking = nil
        enqueueTracking { [weak self] in
            guard let self else { return }
            do {
                if let previous {
                    _ = try? await self.request("team/\(previous.teamID)/time_entries/stop", method: "POST")
                }
                let json = try await self.request(
                    "team/\(team)/time_entries/start", method: "POST", body: ["tid": task.id])
                // L'heure de départ retenue par ClickUp.
                if let started = Self.makeTracking(json["data"] as? [String: Any], team: team), self.tracking == new {
                    var started = started
                    started.withTimer = withTimer
                    self.tracking = started
                }
            } catch {
                if self.tracking == new { self.tracking = previous }
                self.report(String(localized: "Chrono non lancé"), error)
            }
        }
    }

    /// Arrête le chrono ClickUp en cours.
    func stopTracking() {
        guard let current = tracking else { return }
        tracking = nil
        pausedTracking = nil
        enqueueTracking { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.request("team/\(current.teamID)/time_entries/stop", method: "POST")
            } catch {
                if self.tracking == nil { self.tracking = current }
                self.report(String(localized: "Chrono non arrêté"), error)
            }
        }
    }

    /// Pomodoro de 25 minutes sur la tâche, chronométré dans ClickUp le temps qu'il dure.
    func startPomodoro(on task: ClickUpTask) {
        timer?.start(minutes: 25, kind: .pomodoro, subject: task.name)
        startTracking(task, withTimer: true)
    }

    /// Le minuteur change : un chrono lancé avec lui le suit (pause, reprise, fin).
    func timerChanged(_ event: TimerController.Event) {
        switch event {
        case .paused:
            guard let current = tracking, current.withTimer else { return }
            stopTracking()
            pausedTracking = current
        case .resumed:
            guard let paused = pausedTracking,
                let task = (openTasks + tasks).first(where: { $0.id == paused.taskID })
            else { return }
            startTracking(task, withTimer: true)
        case .ended:
            pausedTracking = nil
            if tracking?.withTimer == true { stopTracking() }
        }
    }

    /// Les appels de chrono partent dans l'ordre : un arrêt ne doit pas doubler le départ suivant.
    private func enqueueTracking(_ operation: @escaping @MainActor () async -> Void) {
        let previous = trackingQueue
        trackingQueue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func fetchCurrentTracking(team: String) async throws -> ClickUpTracking? {
        let json = try await request("team/\(team)/time_entries/current")
        return Self.makeTracking(json["data"] as? [String: Any], team: team)
    }

    /// Reprend le chrono lu chez ClickUp (lancé ou arrêté dans l'app), sauf pendant un appel en cours.
    private func syncTracking(_ current: ClickUpTracking?) {
        guard !isTrackingBusy else { return }
        if current?.taskID == tracking?.taskID, current?.teamID == tracking?.teamID {
            if var current, let tracking {
                current.withTimer = tracking.withTimer
                if current != tracking { self.tracking = current }
            }
            return
        }
        // Un Pomodoro en pause a arrêté le chrono exprès : on ne l'oublie pas.
        if current == nil, pausedTracking != nil { return }
        tracking = current
    }

    /// Un appel de chrono est peut-être encore en route (moins de 3 s depuis le dernier).
    private var isTrackingBusy: Bool {
        guard let start = tracking?.start else { return false }
        return Date().timeIntervalSince(start) < 3
    }

    // MARK: - Commentaires

    /// Lit le dernier commentaire des tâches récentes qui ont changé depuis la dernière lecture.
    private func loadComments(for recent: [ClickUpTask]) async {
        for task in recent {
            guard let updated = task.updated, commentsReadAt[task.id] != updated else { continue }
            guard let comments = try? await fetchComments(of: task.id) else { continue }
            commentsReadAt[task.id] = updated
            let weekAgo = Date().addingTimeInterval(-7 * 86_400)
            let latest = comments.filter { ($0.date ?? .distantPast) > weekAgo }.max {
                ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
            }
            if latestComments[task.id] != latest { latestComments[task.id] = latest }
        }
    }

    private func fetchComments(of taskID: String) async throws -> [ClickUpComment] {
        let json = try await request("task/\(taskID)/comment")
        return (json["comments"] as? [[String: Any]] ?? []).compactMap { Self.makeComment($0, me: userID) }
    }

    // MARK: - Claude

    /// Description et commentaires de la tâche, pour Claude.
    private func details(of task: ClickUpTask) async throws -> (description: String, url: String, comments: [ClickUpComment]) {
        let json = try await request("task/\(task.id)")
        let description = json["text_content"] as? String ?? json["description"] as? String ?? ""
        let url = json["url"] as? String ?? "https://app.clickup.com/t/\(task.id)"
        let comments = (try? await fetchComments(of: task.id)) ?? []
        return (description, url, comments)
    }

    /// Claude résume la tâche (description et derniers commentaires) dans l'onglet Claude.
    func summarize(_ task: ClickUpTask) {
        guard let ask else { return }
        Task {
            do {
                let details = try await details(of: task)
                ask.ask(
                    ClaudePrompts.taskSummary(
                        task, description: details.description,
                        comments: details.comments.map { String(localized: "\($0.author) : \($0.text)", comment: "Auteur : commentaire") }))
            } catch {
                report(String(localized: "Tâche non lue"), error)
            }
        }
    }

    /// Démarre une session Claude Code dans ce dossier, avec la tâche pour consigne.
    func startClaudeSession(on task: ClickUpTask, in cwd: String) {
        guard let claudeCode else { return }
        Task {
            do {
                let details = try await details(of: task)
                let prompt = ClaudePrompts.taskSession(task, description: details.description, url: details.url)
                switch await claudeCode.startSession(in: cwd, prompt: prompt) {
                case .sent(let app), .pasted(let app):
                    show(String(localized: "Session Claude Code lancée dans \(app)"))
                case .failed(let message):
                    show(String(localized: "Session non lancée : \(message)"), isError: true)
                }
            } catch {
                report(String(localized: "Tâche non lue"), error)
            }
        }
    }

    /// Claude propose des sous-tâches, à choisir avant de les créer.
    func breakDown(_ task: ClickUpTask) {
        breakdown = ClickUpBreakdown(task: task)
        Task {
            do {
                let details = try await details(of: task)
                let answer = try await ClaudeAsk.complete(
                    ClaudePrompts.taskBreakdown(task, description: details.description))
                let items = Self.subtaskLines(answer)
                guard breakdown?.task.id == task.id else { return }
                if items.isEmpty {
                    breakdown?.phase = .failed(String(localized: "Claude n'a pas proposé de sous-tâches."))
                } else {
                    breakdown?.items = items
                    breakdown?.selected = Set(items.indices)
                    breakdown?.phase = .ready
                }
            } catch {
                guard breakdown?.task.id == task.id else { return }
                let message = (error as? ClaudeAsk.CompletionError)?.message ?? Self.describe(error)
                breakdown?.phase = .failed(message)
            }
        }
    }

    func toggleSubtask(_ index: Int) {
        guard var current = breakdown else { return }
        if current.selected.contains(index) { current.selected.remove(index) } else { current.selected.insert(index) }
        breakdown = current
    }

    /// Crée les sous-tâches cochées sous la tâche, assignées à moi.
    func createSubtasks() {
        guard let current = breakdown, current.phase == .ready else { return }
        let names = current.items.indices.filter { current.selected.contains($0) }.map { current.items[$0] }
        guard !names.isEmpty else { return }
        breakdown?.phase = .creating
        Task {
            var created = 0
            for name in names {
                var body: [String: Any] = ["name": name, "parent": current.task.id]
                if let userID { body["assignees"] = [userID] }
                do {
                    _ = try await request("list/\(current.task.listID)/task", method: "POST", body: body)
                    created += 1
                } catch {
                    report(String(localized: "Sous-tâche non créée"), error)
                    break
                }
            }
            breakdown = nil
            if created > 0 {
                show(created == 1 ? String(localized: "1 sous-tâche créée") : String(localized: "\(created) sous-tâches créées"))
                refresh()
            }
        }
    }

    // MARK: - API

    /// Appel à l'API (v2 par défaut ; v3 pour le chat). Une erreur de ClickUp remonte avec son message.
    func request(
        _ path: String, version: Int = 2, method: String = "GET", query: [URLQueryItem] = [],
        body: [String: Any]? = nil
    ) async throws -> [String: Any] {
        guard let token, var components = URLComponents(string: "https://api.clickup.com/api/v\(version)/\(path)") else {
            throw ClickUpError.unauthorized
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue(token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw ClickUpError.unauthorized }
        guard (200..<300).contains(code) else {
            throw ClickUpError.api(Self.errorMessage(data) ?? String(localized: "erreur \(code)"))
        }
        guard !data.isEmpty else { return [:] }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    // MARK: - Logique (testée)

    nonisolated static func makeTask(_ json: [String: Any]) -> ClickUpTask? {
        guard let id = json["id"] as? String, let name = json["name"] as? String else { return nil }
        let status = json["status"] as? [String: Any]
        let list = json["list"] as? [String: Any]
        let priority = (json["priority"] as? [String: Any])?["id"] as? String
        func date(_ key: String) -> Date? {
            (json[key] as? String).flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        }
        return ClickUpTask(
            id: id,
            name: name.isEmpty ? String(localized: "Sans titre") : name,
            status: status?["status"] as? String ?? "",
            statusType: status?["type"] as? String ?? "open",
            statusColor: Color(hex: status?["color"] as? String) ?? .gray,
            due: date("due_date"),
            hasTime: json["due_date_time"] as? Bool ?? false,
            priority: priority.flatMap(Int.init),
            listID: list?["id"] as? String ?? "",
            listName: list?["name"] as? String ?? "",
            updated: date("date_updated"),
            teamID: json["team_id"] as? String ?? ""
        )
    }

    /// Les statuts d'une liste, dans leur ordre chez ClickUp.
    nonisolated static func makeStatuses(_ json: [[String: Any]]) -> [ClickUpListStatus] {
        func order(_ item: [String: Any]) -> Int {
            (item["orderindex"] as? Int) ?? (item["orderindex"] as? String).flatMap(Int.init) ?? 0
        }
        return json.sorted { order($0) < order($1) }.compactMap { item in
            guard let name = item["status"] as? String else { return nil }
            return ClickUpListStatus(
                name: name, type: item["type"] as? String ?? "custom", hex: item["color"] as? String)
        }
    }

    /// Le chrono en cours renvoyé par ClickUp (`nil` s'il n'y en a pas).
    nonisolated static func makeTracking(_ json: [String: Any]?, team: String) -> ClickUpTracking? {
        guard let json, let task = json["task"] as? [String: Any], let id = task["id"] as? String else { return nil }
        let start = (json["start"] as? String).flatMap(Double.init) ?? (json["start"] as? Double)
        return ClickUpTracking(
            taskID: id, taskName: task["name"] as? String ?? String(localized: "Tâche"), teamID: team,
            start: start.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date())
    }

    /// Un commentaire ; il me mentionne s'il contient une étiquette à mon nom.
    nonisolated static func makeComment(_ json: [String: Any], me: Int?) -> ClickUpComment? {
        guard let id = (json["id"] as? String) ?? (json["id"] as? Int).map(String.init) else { return nil }
        let user = json["user"] as? [String: Any]
        let text = (json["comment_text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let parts = json["comment"] as? [[String: Any]] ?? []
        let mentions = parts.contains { part in
            guard part["type"] as? String == "tag", let me else { return false }
            return ((part["user"] as? [String: Any])?["id"] as? Int) == me
        }
        return ClickUpComment(
            id: id, text: text,
            author: user?["username"] as? String ?? user?["email"] as? String ?? String(localized: "Quelqu'un"),
            authorID: user?["id"] as? Int,
            date: (json["date"] as? String).flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) },
            mentionsMe: mentions)
    }

    /// Les membres des espaces de travail (identifiant → nom).
    nonisolated static func makeMembers(_ teams: [[String: Any]]) -> [Int: String] {
        var result: [Int: String] = [:]
        for team in teams {
            for member in team["members"] as? [[String: Any]] ?? [] {
                guard let user = member["user"] as? [String: Any], let id = user["id"] as? Int else { continue }
                result[id] = user["username"] as? String ?? user["email"] as? String ?? result[id]
            }
        }
        return result
    }

    /// Les sous-tâches de la réponse de Claude : une par ligne, sans puces ni numéros.
    nonisolated static func subtaskLines(_ answer: String) -> [String] {
        let bullets = CharacterSet(charactersIn: "-*•–·").union(.whitespaces)
        return answer.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = String(raw).trimmingCharacters(in: bullets)
            // « 1. », « 2) »
            if let range = line.range(of: #"^\d+[.)]\s*"#, options: .regularExpression) { line.removeSubrange(range) }
            line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.count <= 120, !line.hasSuffix(":") else { return nil }
            return line
        }.prefix(10).map { $0 }
    }

    /// Le message d'erreur d'une réponse de ClickUp (« err », ou « message » en v3).
    nonisolated static func errorMessage(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let message = json["err"] as? String ?? json["message"] as? String ?? json["error"] as? String
        return message?.isEmpty == false ? message : nil
    }

    /// Du jour, en retard, ou en cours : sans échéance, un statut intermédiaire choisi
    /// (tous sans choix).
    nonisolated static func isRelevant(_ task: ClickUpTask, now: Date, activeStatuses: Set<String>? = nil) -> Bool {
        if task.statusType == "done" || task.statusType == "closed" { return false }
        if let due = task.due,
            let dayEnd = Calendar.current.date(
                byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)), due < dayEnd
        {
            return true
        }
        guard task.isInProgress else { return false }
        return activeStatuses?.contains(task.status.lowercased()) ?? true
    }

    /// Le statut « terminé » d'une liste : de type « closed », sinon « done ».
    nonisolated static func doneStatus(in statuses: [[String: Any]]) -> String? {
        for type in ["closed", "done"] {
            if let status = statuses.first(where: { $0["type"] as? String == type })?["status"] as? String {
                return status
            }
        }
        return nil
    }

    /// En retard d'abord, puis la journée (sans heure, puis par heure), puis en cours sans échéance ;
    /// à égalité, la plus prioritaire.
    nonisolated static func order(
        _ a: ClickUpTask, _ b: ClickUpTask,
        today: Date = Calendar.current.startOfDay(for: Date())
    ) -> Bool {
        func rank(_ task: ClickUpTask) -> Int {
            guard let due = task.due else { return 3 }
            if due < today { return 0 }
            return task.hasTime ? 2 : 1
        }
        let (ra, rb) = (rank(a), rank(b))
        if ra != rb { return ra < rb }
        if let da = a.due, let db = b.due, da != db { return da < db }
        return (a.priority ?? 5) < (b.priority ?? 5)
    }
}

enum ClickUpError: Error, Equatable {
    case unauthorized, noDoneStatus
    /// Refus de ClickUp, avec son message.
    case api(String)
}

extension Color {
    /// Couleur « #rrggbb » (celle des statuts ClickUp).
    init?(hex: String?) {
        guard var hex else { return nil }
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
