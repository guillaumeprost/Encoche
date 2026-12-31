import AppKit
import Observation

/// Suit la pull request de la branche de chaque session Claude Code (par la commande `gh`) :
/// prévient quand la CI passe ou échoue, quand quelqu'un commente ou relit, et quand la PR
/// est fusionnée. Sur un échec ou un commentaire, un bouton renvoie le travail à la session.
@Observable
@MainActor
final class ClaudePRWatch {
    struct PullRequest: Equatable, Sendable {
        enum Checks: Equatable, Sendable { case none, pending, success, failure }

        let number: Int
        let title: String
        let url: URL
        /// OPEN, MERGED ou CLOSED.
        let state: String
        let checks: Checks
        /// Noms des vérifications en échec.
        let failing: [String]
        /// Commentaires et relectures, pour repérer les nouveaux.
        let feedbackCount: Int
        /// Auteur et début du dernier commentaire ou relecture.
        let lastFeedback: (author: String, text: String)?
        /// CHANGES_REQUESTED, APPROVED, REVIEW_REQUIRED…
        let reviewDecision: String?

        static func == (a: PullRequest, b: PullRequest) -> Bool {
            a.number == b.number && a.url == b.url && a.state == b.state && a.checks == b.checks && a.failing == b.failing
                && a.feedbackCount == b.feedbackCount && a.reviewDecision == b.reviewDecision
        }
    }

    /// Ce qui mérite une notification entre deux lectures d'une même PR.
    enum Change: Equatable {
        case opened, checksPassed
        case checksFailed([String])
        case feedback, merged
    }

    /// Réponse de `gh` : une panne (hors ligne, limite atteinte…) ne veut pas dire « pas de PR ».
    enum Reading: Equatable, Sendable {
        case found(PullRequest)
        case none, failed
    }

    /// PR de chaque dossier de projet suivi.
    private(set) var pullRequests: [String: PullRequest] = [:]

    private let claudeCode: ClaudeCodeMonitor
    private let settings: AppSettings
    private let alerts: AlertCenter
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isPolling = false
    /// Dossiers vus sans PR : la prochaine est donc nouvelle. Une PR déjà là au premier regard n'est
    /// pas annoncée.
    @ObservationIgnored private var withoutPR: Set<String> = []

    /// Une session finie depuis plus longtemps n'est plus suivie.
    nonisolated static let followWindow: TimeInterval = 3 * 3600
    nonisolated static let interval: TimeInterval = 60

    init(claudeCode: ClaudeCodeMonitor, settings: AppSettings, alerts: AlertCenter) {
        self.claudeCode = claudeCode
        self.settings = settings
        self.alerts = alerts
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            self?.poll()
        }
    }

    /// PR de la session (celle de la branche de son dossier).
    func pullRequest(for session: ClaudeCodeSession) -> PullRequest? { pullRequests[session.cwd] }

    private func poll(now: Date = Date()) {
        guard settings.claudePRWatch, !isPolling, let gh = Self.ghPath else { return }
        let folders = Set(
            claudeCode.sessions
                .filter { $0.state != .inactive || now.timeIntervalSince($0.updatedAt) < Self.followWindow }
                .map(\.cwd)
                .filter { !$0.isEmpty })
        // Plus suivie : son dernier état connu ne reste pas affiché.
        if pullRequests.keys.contains(where: { !folders.contains($0) }) {
            pullRequests = pullRequests.filter { folders.contains($0.key) }
        }
        withoutPR.formIntersection(folders)
        guard !folders.isEmpty else { return }
        isPolling = true
        Task {
            var results: [String: Reading] = [:]
            await withTaskGroup(of: (String, Reading).self) { group in
                for folder in folders {
                    group.addTask { (folder, await Self.fetch(gh: gh, in: folder)) }
                }
                for await (folder, reading) in group { results[folder] = reading }
            }
            apply(results)
            isPolling = false
        }
    }

    func apply(_ results: [String: Reading]) {
        for (folder, reading) in results {
            switch reading {
            case .failed: continue
            case .none:
                pullRequests[folder] = nil
                withoutPR.insert(folder)
            case .found(let pr):
                let previous = pullRequests[folder]
                pullRequests[folder] = pr
                let wasWithout = withoutPR.remove(folder) != nil
                guard previous != nil || wasWithout else { continue }
                for change in Self.changes(from: previous, to: pr) { announce(change, pr, folder: folder) }
            }
        }
    }

    /// Différences qui valent une notification (rien quand la PR change de numéro sans être neuve).
    nonisolated static func changes(from old: PullRequest?, to new: PullRequest) -> [Change] {
        guard let old, old.number == new.number, old.url == new.url else {
            return new.state == "OPEN" ? [.opened] : []
        }
        var list: [Change] = []
        if old.state != "MERGED", new.state == "MERGED" { list.append(.merged) }
        if old.checks != new.checks || old.failing != new.failing {
            switch new.checks {
            case .failure where old.checks != .failure || !Set(new.failing).isSubset(of: old.failing):
                list.append(.checksFailed(new.failing))
            case .success where old.checks == .pending || old.checks == .failure:
                list.append(.checksPassed)
            default: break
            }
        }
        if new.feedbackCount > old.feedbackCount { list.append(.feedback) }
        return list
    }

    private func announce(_ change: Change, _ pr: PullRequest, folder: String) {
        let session = activeSession(in: folder)
        let project = ClaudeCodeSession.projectName(for: folder)
        var alert: NotchAlert
        switch change {
        case .opened:
            alert = NotchAlert(
                icon: .symbol("arrow.triangle.pull", .purple), source: project, title: String(localized: "PR #\(pr.number) ouverte"),
                body: pr.title, action: .openURL(pr.url))
        case .merged:
            alert = NotchAlert(
                icon: .symbol("arrow.triangle.merge", .purple), source: project, title: String(localized: "PR #\(pr.number) fusionnée"),
                body: pr.title, action: .openURL(pr.url))
        case .checksPassed:
            alert = NotchAlert(
                icon: .symbol("checkmark.seal.fill", .green), source: project, title: String(localized: "CI verte · PR #\(pr.number)"),
                body: pr.title, action: .openURL(pr.url))
        case .checksFailed(let failing):
            alert = NotchAlert(
                icon: .symbol("xmark.seal.fill", .red), source: project, title: String(localized: "CI en échec · PR #\(pr.number)"),
                body: failing.isEmpty ? pr.title : failing.prefix(3).joined(separator: ", "), action: .openURL(pr.url))
            if let session {
                alert.buttons = [
                    .init(label: String(localized: "Faire corriger par Claude"), role: .primary) { [weak self] in
                        self?.send(ClaudePrompts.fixCI(number: pr.number, failing: failing), to: session.id)
                    },
                    .init(label: String(localized: "Voir", comment: "Button: open the pull request"), role: .normal) {
                        NSWorkspace.shared.open(pr.url)
                    },
                ]
                alert.expires = true
            }
        case .feedback:
            let who = pr.lastFeedback.map { "\($0.author) : \($0.text)" }
            alert = NotchAlert(
                icon: .symbol("text.bubble.fill", .blue), source: project,
                title: pr.reviewDecision == "CHANGES_REQUESTED"
                    ? String(localized: "Changements demandés · PR #\(pr.number)")
                    : String(localized: "Nouveau commentaire · PR #\(pr.number)"),
                body: who ?? pr.title, action: .openURL(pr.url))
            if let session {
                alert.buttons = [
                    .init(label: String(localized: "Demander à Claude"), role: .primary) { [weak self] in
                        self?.send(ClaudePrompts.addressReview(number: pr.number), to: session.id)
                    },
                    .init(label: String(localized: "Voir", comment: "Button: open the pull request"), role: .normal) {
                        NSWorkspace.shared.open(pr.url)
                    },
                ]
                alert.expires = true
            }
        }
        alerts.post(alert)
    }

    private func activeSession(in folder: String) -> ClaudeCodeSession? {
        claudeCode.sessions
            .filter { $0.cwd == folder && $0.state != .inactive }
            .max { $0.updatedAt < $1.updatedAt }
    }

    /// Confie la PR à Claude (CI à corriger, sinon relecture à traiter) : à la session de son
    /// dossier si elle tourne encore, sinon à une nouvelle.
    func handToClaude(_ url: URL) async -> ClaudeReply.Outcome {
        let folders = pullRequests.filter { $0.value.url == url }.keys.sorted()
        guard let folder = folders.first(where: { activeSession(in: $0) != nil }) ?? folders.first,
            let pr = pullRequests[folder]
        else { return .failed(String(localized: "Dossier introuvable")) }
        let prompt =
            pr.checks == .failure
            ? ClaudePrompts.fixCI(number: pr.number, failing: pr.failing) : ClaudePrompts.addressReview(number: pr.number)
        guard let session = activeSession(in: folder) else {
            return await claudeCode.startSession(in: folder, prompt: prompt)
        }
        return await claudeCode.reply(prompt, to: session.id)
    }

    private func send(_ text: String, to sessionID: String) {
        let claudeCode = claudeCode
        let alerts = alerts
        Task {
            if case .failed(let reason) = await claudeCode.reply(text, to: sessionID) {
                alerts.post(
                    NotchAlert(
                        icon: .symbol("exclamationmark.triangle.fill", .orange), source: "Claude Code",
                        title: String(localized: "Message non envoyé"), body: reason))
            }
        }
    }

    // MARK: - gh

    nonisolated static let ghPath: String? = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    nonisolated static let fields = "number,title,url,state,statusCheckRollup,reviewDecision,reviews,comments"

    /// Au-delà, `gh` est bloqué (réseau) : on l'arrête pour ne pas retenir le suivi.
    nonisolated static let timeout: TimeInterval = 20

    /// PR de la branche en cours du dossier, `.none` sans PR (ou hors d'un dépôt).
    nonisolated static func fetch(gh: String, in folder: String) async -> Reading {
        guard FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent(".git")) else { return .none }
        return await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: gh)
            process.arguments = ["pr", "view", "--json", fields]
            process.currentDirectoryURL = URL(fileURLWithPath: folder)
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            environment["GH_PROMPT_DISABLED"] = "1"
            environment["NO_COLOR"] = "1"
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            let errors = Pipe()
            process.standardError = errors
            do { try process.run() } catch { return .failed }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                return message.localizedCaseInsensitiveContains("no pull requests found") ? .none : .failed
            }
            return parse(data).map(Reading.found) ?? .failed
        }.value
    }

    nonisolated static func parse(_ data: Data) -> PullRequest? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let number = json["number"] as? Int,
            let link = json["url"] as? String, let url = URL(string: link)
        else { return nil }
        let rollup = json["statusCheckRollup"] as? [[String: Any]] ?? []
        let (checks, failing) = checksState(rollup)
        let reviews = (json["reviews"] as? [[String: Any]] ?? []).filter { ($0["state"] as? String) != "PENDING" }
        let comments = json["comments"] as? [[String: Any]] ?? []
        let latest = (reviews + comments).max { (date($0) ?? .distantPast) < (date($1) ?? .distantPast) }
        let lastFeedback = latest.map { item -> (String, String) in
            let author = ((item["author"] as? [String: Any])?["login"] as? String) ?? String(localized: "Quelqu'un")
            let body = (item["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let text = body.isEmpty ? reviewLabel(item["state"] as? String) : String(body.prefix(140))
            return (author, text)
        }
        return PullRequest(
            number: number, title: json["title"] as? String ?? "", url: url, state: json["state"] as? String ?? "OPEN",
            checks: checks, failing: failing, feedbackCount: reviews.count + comments.count,
            lastFeedback: lastFeedback.map { (author: $0.0, text: $0.1) },
            reviewDecision: (json["reviewDecision"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// État global des vérifications (GitHub Actions et statuts externes) et celles en échec.
    nonisolated static func checksState(_ rollup: [[String: Any]]) -> (PullRequest.Checks, [String]) {
        guard !rollup.isEmpty else { return (.none, []) }
        let failedConclusions: Set<String> = ["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE", "ERROR"]
        var failing: [String] = []
        var pending = false
        for check in rollup {
            let name = (check["name"] as? String) ?? (check["context"] as? String) ?? "?"
            if let state = check["state"] as? String, check["status"] == nil {
                // Statut externe (StatusContext).
                if failedConclusions.contains(state) { failing.append(name) } else if state != "SUCCESS" { pending = true }
            } else if (check["status"] as? String) != "COMPLETED" {
                pending = true
            } else if let conclusion = check["conclusion"] as? String, failedConclusions.contains(conclusion) {
                failing.append(name)
            }
        }
        if !failing.isEmpty { return (.failure, failing) }
        return (pending ? .pending : .success, [])
    }

    private nonisolated static func date(_ item: [String: Any]) -> Date? {
        let text = (item["submittedAt"] as? String) ?? (item["createdAt"] as? String)
        return text.flatMap { ISO8601DateFormatter().date(from: $0) }
    }

    private nonisolated static func reviewLabel(_ state: String?) -> String {
        switch state {
        case "APPROVED": String(localized: "a approuvé")
        case "CHANGES_REQUESTED": String(localized: "demande des changements")
        default: String(localized: "a relu")
        }
    }
}
