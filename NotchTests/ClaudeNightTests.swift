import Foundation
import Testing

@testable import Encoche

private func session(_ id: String, _ state: ClaudeCodeSession.State, ago: TimeInterval = 0) -> ClaudeCodeSession {
    ClaudeCodeSession(id: id, cwd: "/tmp/\(id)", state: state, updatedAt: Date().addingTimeInterval(-ago))
}

private func apiError(_ text: String, at timestamp: String = "2026-12-17T20:00:00.000Z") throws -> String {
    let entry: [String: Any] = [
        "type": "assistant", "uuid": "e1", "isApiErrorMessage": true, "timestamp": timestamp,
        "message": ["content": [["type": "text", "text": text]]],
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: entry), as: UTF8.self) + "\n"
}

struct ClaudeFailureTests {
    @Test func readsTheLimitAndItsEnd() throws {
        let text = try apiError("You've hit your limit · resets 12:10am (Europe/Paris)")
        let failure = try #require(ClaudeCodeMonitor.apiFailure(in: text))
        #expect(failure.kind == .limit)
        // 20 h UTC = 21 h à Paris : le prochain 0 h 10 est à 23 h 10 UTC.
        #expect(failure.resetsAt == ISO8601DateFormatter().date(from: "2026-12-17T23:10:00Z"))
    }

    @Test func otherErrorsAreNotLimits() throws {
        #expect(ClaudeCodeMonitor.apiFailure(in: try apiError("API Error: Connection lost mid-response."))?.kind == .error)
        #expect(ClaudeCodeMonitor.apiFailure(in: try apiError("API Error: 429 rate limit exceeded"))?.kind == .error)
        let resumed = try apiError("You've hit your limit · resets 3pm") + #"{"type":"user","message":{"content":"continue"}}"#
        #expect(ClaudeCodeMonitor.apiFailure(in: resumed) == nil)
    }

    @Test func aDatedResetIsLeftToTheQuota() {
        #expect(ClaudeCodeMonitor.resetDate(in: "weekly limit · resets Dec 20 at 3pm", after: Date()) == nil)
    }
}

struct ClaudeNightDecisionTests {
    private let now = Date()

    @Test func sendsOnlyAfterANormalEnd() {
        var done = session("a", .done)
        done.lastMessage = "C'est fait."
        #expect(ClaudeNight.decision(for: done, doneFor: 2) == .wait)
        #expect(ClaudeNight.decision(for: done, doneFor: 10) == .send)
        done.lastMessage = "J'ai trouvé deux pistes.\n\n**Laquelle préfères-tu ?**\n"
        #expect(ClaudeNight.decision(for: done, doneFor: 10) == .hold(.question))
        done.failure = .init(id: "e", kind: .error)
        #expect(ClaudeNight.decision(for: done, doneFor: 10) == .hold(.error))
        done.failure = .init(id: "e", kind: .limit)
        #expect(ClaudeNight.decision(for: done, doneFor: 10) == .wait)
        for state in [ClaudeCodeSession.State.working, .waiting, .idle] {
            #expect(ClaudeNight.decision(for: session("a", state), doneFor: 10) == .wait)
        }
    }

    @Test func resumesAfterTheLongestLimit() {
        let soon = now.addingTimeInterval(3600)
        let failure = ClaudeCodeSession.Failure(id: "e", kind: .limit, resetsAt: soon)
        #expect(ClaudeNight.resumeDate(failure, fiveHour: nil, week: nil, now: now) == soon.addingTimeInterval(60))
        // Semaine épuisée : trop long.
        let week = ClaudeQuota.Limit(used: 1, resetsAt: now.addingTimeInterval(3 * 86400))
        #expect(ClaudeNight.resumeDate(failure, fiveHour: nil, week: week, now: now) == nil)
        let unknown = ClaudeCodeSession.Failure(id: "e", kind: .limit)
        let fiveHour = ClaudeQuota.Limit(used: 0.9, resetsAt: soon)
        #expect(ClaudeNight.resumeDate(unknown, fiveHour: fiveHour, week: nil, now: now) == soon.addingTimeInterval(60))
        #expect(ClaudeNight.resumeDate(unknown, fiveHour: nil, week: nil, now: now) == nil)
        // Relevé périmé : cette limite est déjà passée.
        let stale = ClaudeQuota.Limit(used: 0.9, resetsAt: now.addingTimeInterval(-60))
        #expect(ClaudeNight.resumeDate(unknown, fiveHour: stale, week: nil, now: now) == nil)
    }
}

/// La boucle complète, avec les événements de Claude Code et un envoi simulé.
@MainActor
final class ClaudeNightLoopTests {
    private let folder = TemporaryFolder()
    private let monitor = ClaudeCodeMonitor(listens: false)
    private let night: ClaudeNight
    private let power: ClaudePower
    private var held: [ClaudePower.Plan] = []
    private var screenOffs = 0
    private var filmPlaying = false
    private var sent: [String] = []
    private var outcome = ClaudeReply.Outcome.sent(app: "iTerm")
    private var slept = 0
    private var idle: TimeInterval = 1000

    init() {
        night = ClaudeNight(
            claudeCode: monitor, quota: ClaudeQuota(), settings: AppSettings(), alerts: AlertCenter(), storage: nil, runs: false)
        power = ClaudePower(
            claudeCode: monitor, night: night, settings: AppSettings(), battery: BatteryMonitor(),
            presence: UserPresence(listens: false), alerts: AlertCenter(), runs: false)
        night.send = { [unowned self] text, _, _ in
            if case .sent = outcome { sent.append(text) }
            return outcome
        }
        night.idleTime = { [unowned self] in idle }
        // Ni réglages réels ni vraie assertion : le Mac de test n'est pas touché.
        power.options = { .init(keepAwake: true, onBattery: false) }
        power.onMains = { true }
        power.saverDelay = { nil }
        power.startSaver = {}
        power.idleTime = { [unowned self] in idle }
        power.sleepMac = { [unowned self] in slept += 1 }
        power.turnScreenOff = { [unowned self] in screenOffs += 1 }
        power.displayHeldByAnotherApp = { [unowned self] in filmPlaying }
        power.apply = { [unowned self] in held.append($0) }
    }

    private func event(_ name: String, _ extra: [String: Any] = [:]) {
        var event: [String: Any] = ["session_id": "s", "hook_event_name": name, "cwd": "/tmp/projet"]
        event.merge(extra) { $1 }
        monitor.handle(event)
    }

    @Test func sendsTheQueueOneByOne() async {
        let start = Date()
        event("UserPromptSubmit", ["prompt": "un"])
        night.enqueue("deux", for: "s")
        night.enqueue("trois", for: "s")
        await night.tick(now: start)
        #expect(sent.isEmpty)
        event("Stop", ["last_assistant_message": "Fini."])
        await night.tick(now: start.addingTimeInterval(10))
        await night.tick(now: start.addingTimeInterval(20))
        #expect(sent == ["deux"])
        // Pas la suivante tant que Claude n'a pas démarré puis fini.
        await night.tick(now: start.addingTimeInterval(30))
        #expect(sent == ["deux"])
        event("UserPromptSubmit", ["prompt": "deux"])
        await night.tick(now: start.addingTimeInterval(35))
        event("Stop", ["last_assistant_message": "Fini."])
        await night.tick(now: start.addingTimeInterval(40))
        await night.tick(now: start.addingTimeInterval(50))
        #expect(sent == ["deux", "trois"])
        #expect(night.queue.isEmpty)
    }

    @Test func aQuickAnswerIsNotAFailedStart() async {
        let start = Date()
        event("UserPromptSubmit")
        night.enqueue("deux", for: "s")
        event("Stop", ["last_assistant_message": "Fini."])
        await night.tick(now: start)
        await night.tick(now: start.addingTimeInterval(10))
        #expect(sent == ["deux"])
        // Commencée et finie entre deux passages.
        event("UserPromptSubmit", ["prompt": "deux"])
        event("Stop", ["last_assistant_message": "Fini."])
        await night.tick(now: start.addingTimeInterval(20))
        await night.tick(now: start.addingTimeInterval(90))
        #expect(night.holds["s"] == nil)
    }

    @Test func neverTypesOverAPermissionRequest() async {
        event("UserPromptSubmit")
        event("Notification", ["message": "Claude needs your permission to use Bash"])
        #expect(monitor.sessions.first?.state == .waiting)
        guard case .failed = await monitor.reply("salut", to: "s") else {
            Issue.record("Le message est parti sur la demande d'autorisation")
            return
        }
    }

    @Test func waitsWhileYouTypeAndPausesOnAQuestion() async {
        let start = Date()
        event("UserPromptSubmit")
        night.enqueue("suite", for: "s")
        event("Stop", ["last_assistant_message": "Fini."])
        idle = 1
        await night.tick(now: start)
        await night.tick(now: start.addingTimeInterval(10))
        #expect(sent.isEmpty)
        event("UserPromptSubmit")
        await night.tick(now: start.addingTimeInterval(12))
        event("Stop", ["last_assistant_message": "Je continue ?"])
        idle = 1000
        await night.tick(now: start.addingTimeInterval(15))
        await night.tick(now: start.addingTimeInterval(25))
        #expect(sent.isEmpty)
        #expect(night.holds["s"] == .question)
        #expect(!night.needsMac)
    }

    @Test func aFailedSendIsRetriedThenAbandoned() async {
        let start = Date()
        event("UserPromptSubmit")
        night.enqueue("suite", for: "s")
        event("Stop", ["last_assistant_message": "Fini."])
        outcome = .failed("Écran verrouillé")
        await night.tick(now: start)
        for attempt in 1...ClaudeNight.maxAttempts {
            await night.tick(now: start.addingTimeInterval(Double(attempt) * (ClaudeNight.retryDelay + 10)))
        }
        #expect(night.queue.count == 1)
        #expect(night.holds["s"] == .unreachable("Écran verrouillé"))
    }

    @Test func resumesOnceTheLimitEnds() async throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let path = folder.file("t.jsonl")
        let start = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mma"
        let reset = formatter.string(from: start.addingTimeInterval(3600)).lowercased()
        let timestamp = ISO8601DateFormatter().string(from: start).replacingOccurrences(of: "Z", with: ".000Z")
        event("UserPromptSubmit", ["transcript_path": path.path])
        night.enqueue("suite", for: "s")
        try apiError("You've hit your limit · resets \(reset)", at: timestamp).write(to: path, atomically: true, encoding: .utf8)
        // Claude Code n'envoie pas « Stop » : la session muette est relue.
        await monitor.checkSessions(now: start.addingTimeInterval(30))
        #expect(monitor.sessions.first?.failure?.kind == .limit)
        await night.tick(now: start.addingTimeInterval(40))
        #expect(night.resumes["s"] != nil)
        #expect(night.needsMac)
        await night.tick(now: start.addingTimeInterval(600))
        #expect(sent.isEmpty)
        await night.tick(now: start.addingTimeInterval(3800))
        await night.tick(now: start.addingTimeInterval(3810))
        #expect(sent == ["continue"])
    }

    @Test func sleepsOnceEverythingIsDoneAndYouAreAway() {
        let start = Date()
        power.sleepsWhenDone = true
        power.tick(now: start)
        power.tick(now: start.addingTimeInterval(300))
        #expect(slept == 0)
        event("UserPromptSubmit")
        power.tick(now: start.addingTimeInterval(310))
        #expect(held.last?.holdDisplay == true)
        event("Stop", ["last_assistant_message": "Fini."])
        power.tick(now: start.addingTimeInterval(320))
        idle = 5
        power.tick(now: start.addingTimeInterval(500))
        #expect(slept == 0)
        idle = 1000
        power.tick(now: start.addingTimeInterval(510))
        power.tick(now: start.addingTimeInterval(800))
        #expect(slept == 1)
        #expect(!power.sleepsWhenDone)
        // Trois minutes après la fin, l'écran peut s'éteindre.
        #expect(held.last == ClaudePower.Plan())
    }

    /// Claude travaille puis termine ; `after` secondes plus tard, on regarde l'écran.
    private func finish(at start: Date, after: TimeInterval = 190) {
        event("UserPromptSubmit")
        power.tick(now: start)
        event("Stop", ["last_assistant_message": "Fini."])
        power.tick(now: start.addingTimeInterval(after))
    }

    @Test func turnsTheScreenOffOnceClaudeIsDone() {
        let start = Date()
        idle = 1000
        power.tick(now: start.addingTimeInterval(-10))
        #expect(screenOffs == 0)
        finish(at: start, after: 100)
        #expect(screenOffs == 0)
        power.tick(now: start.addingTimeInterval(190))
        power.tick(now: start.addingTimeInterval(400))
        #expect(screenOffs == 1)
        // Un nouveau travail l'éteindra de nouveau.
        finish(at: start.addingTimeInterval(500))
        #expect(screenOffs == 2)
    }

    @Test func leavesTheScreenOnWhenSomeoneMayBeWatching() {
        let start = Date()
        // Devant le Mac : il ne s'éteindra pas non plus par surprise plus tard.
        idle = 20
        finish(at: start)
        idle = 1000
        power.tick(now: start.addingTimeInterval(1200))
        #expect(screenOffs == 0)
        filmPlaying = true
        finish(at: start.addingTimeInterval(2000))
        #expect(screenOffs == 0)
        filmPlaying = false
        power.options = { .init(screenOffWhenDone: false) }
        finish(at: start.addingTimeInterval(3000))
        #expect(screenOffs == 0)
    }

    @Test func keepsTheMacAwakeForAResumeEvenWithTheScreenOff() {
        let start = Date()
        power.options = { .init(keepAwake: false, onBattery: false) }
        // Une demande en file attend la fin de la session : le Mac doit rester éveillé.
        event("UserPromptSubmit")
        night.enqueue("ensuite", for: "s")
        power.tick(now: start.addingTimeInterval(600))
        #expect(night.needsMac)
        #expect(held.last == ClaudePower.Plan(holdDisplay: false, holdSystem: true))
        power.onMains = { false }
        power.tick(now: start.addingTimeInterval(610))
        #expect(held.last == ClaudePower.Plan(holdDisplay: false, holdSystem: false, blockedByBattery: true))
    }
}

struct ClaudeWatchTests {
    @Test func findsFilesEditedByTwoSessions() {
        var a = session("a", .working)
        var b = session("b", .done)
        a.editedFiles = ["/p/x.swift", "/p/y.swift"]
        b.editedFiles = ["/p/y.swift"]
        #expect(ClaudeWatch.conflicts([a, b]) == [.init(first: "a", second: "b", files: ["/p/y.swift"])])
        a.state = .done
        #expect(ClaudeWatch.conflicts([a, b]).isEmpty)
    }
}

@MainActor
struct ClaudeJournalTests {
    @Test func addsUpTheDayWithoutTheWaiting() {
        let journal = ClaudeJournal(
            claudeCode: ClaudeCodeMonitor(listens: false), settings: AppSettings(), alerts: AlertCenter(), storage: nil, runs: false)
        var clock: TimeInterval = 0
        journal.uptime = { clock }
        var work = session("Notch", .working)
        journal.record([work])
        clock = 600
        work.state = .waiting
        journal.record([work])
        clock = 5000
        work.state = .working
        journal.record([work])
        clock = 5060
        work.state = .done
        work.editedFiles = ["/a", "/b"]
        work.linesAdded = 12
        work.linesRemoved = 3
        journal.record([work])
        journal.record([work])
        let summary = ClaudeJournal.summary(journal.days[ClaudeBriefing.dayKey(Date())])
        #expect(summary?.title == "Journal : 1 demande terminée en 11 min")
        #expect(summary?.lines == ["Notch : 1 demande · 2 fichiers · +12 −3 · 11 min"])
        #expect(ClaudeJournal.summary(nil) == nil)
    }
}

@MainActor
struct ClaudePhoneTests {
    private func allows(_ tool: String, _ input: [String: Any]) -> Bool {
        ClaudePhone.canAllow(tool: tool, input: input, cwd: "/Users/moi/Projet")
    }

    @Test(arguments: [
        "git status", "git diff HEAD", "npm test", "swift test --filter A", "./scripts/test.sh",
        "make test", "npm test -- panier", "xcodebuild -project Notch.xcodeproj -scheme Notch -quiet test", "git diff ./src/a.swift",
    ])
    func knownCommandsCanBeAllowed(command: String) {
        #expect(allows("Bash", ["command": command]))
    }

    @Test(arguments: [
        "git push", "npm install x", "npm testx", "npm test && date", "npm test; date", "npm test\ndate", "git status > f",
        "git diff --output=f", "ls $(id)", "ls `id`", "ls ../autre", "ls /etc", "go build -toolexec=x", "swift test --package-path=/tmp/x",
        "make test deploy", "npm run build -- --publish", "xcodebuild -exportArchive -allowProvisioningUpdates", "xcodebuild archive",
        "xcodebuild -scheme Notch install", "git diff --no-index README.md a", "git diff README.md .env", "ls src/.secret",
    ])
    func otherCommandsCanOnlyBeRefused(command: String) {
        #expect(!allows("Bash", ["command": command]))
    }

    @Test func onlyProjectFilesCanBeAllowed() {
        #expect(allows("Edit", ["file_path": "/Users/moi/Projet/src/a.swift"]))
        for path in [
            "/Users/moi/Projet/.env", "/Users/moi/Projet/.git/config", "/Users/moi/Projet/../a", "/Users/moi/Projet2/a", "/etc/hosts",
        ] {
            #expect(!allows("Write", ["file_path": path]), "\(path)")
        }
        #expect(!allows("WebFetch", ["url": "https://example.com"]))
        #expect(!allows("mcp__mail__send", [:]))
    }

    @Test func linksCannotLeadOutOfTheProject() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: base) }
        let project = base.appendingPathComponent("projet")
        let outside = base.appendingPathComponent("ailleurs")
        for folder in [project.appendingPathComponent("src"), outside] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try files.createSymbolicLink(at: project.appendingPathComponent("lien"), withDestinationURL: outside)
        try files.createSymbolicLink(
            at: project.appendingPathComponent("casse"), withDestinationURL: outside.appendingPathComponent("absent"))
        try files.createSymbolicLink(
            at: project.appendingPathComponent("interne"), withDestinationURL: project.appendingPathComponent("src"))

        func allows(_ path: String) -> Bool {
            ClaudePhone.canAllow(tool: "Write", input: ["file_path": project.path + "/" + path], cwd: project.path)
        }
        #expect(allows("src/nouveau.swift"))
        #expect(allows("nouveau/dossier/a.swift"))
        #expect(allows("interne/nouveau.swift"))
        #expect(!allows("lien/nouveau.plist"))
        #expect(!allows("lien/nouveau/dossier.plist"))
        #expect(!allows("casse"))
        #expect(!allows("src/../../a"))
    }

    @Test(arguments: ["/Users/moi", "/Users", "/", ""])
    func theHomeFolderIsNotAProject(cwd: String) {
        #expect(
            !ClaudePhone.canAllow(
                tool: "Write", input: ["file_path": "/Users/moi/Library/LaunchAgents/x.plist"], cwd: cwd, home: "/Users/moi"))
    }

    @Test func onlyThePlainCommandCanBeAllowed() {
        #expect(allows("Bash", ["command": "git status", "description": "État", "timeout": 1000]))
        #expect(!allows("Bash", ["command": "git status", "dangerouslyDisableSandbox": true]))
    }

    private func preview(_ tool: String, _ input: [String: Any]) -> (text: String, isComplete: Bool) {
        ClaudePhone.preview(
            PendingPermission(
                sessionID: "s", projectName: "p", toolName: tool, summary: "résumé", suggestions: [], input: input, reply: testReply()),
            cwd: "/Users/moi/Projet")
    }

    @Test func thePhoneShowsEverythingItCanAllow() {
        let path = "/Users/moi/Projet/src/a.swift"
        let content = (1...30).map { "ligne \($0)" }.joined(separator: "\n")
        let write = preview("Write", ["file_path": path, "content": content])
        #expect(write.isComplete)
        #expect(write.text.hasPrefix("src/a.swift\n+ ligne 1\n"))
        #expect(write.text.hasSuffix("+ ligne 30"))

        let long = preview("Write", ["file_path": path, "content": String(repeating: "é", count: 5000)])
        #expect(!long.isComplete)
        #expect(long.text.utf8.count < 3100)

        let notebook = preview("NotebookEdit", ["notebook_path": "/Users/moi/Projet/a.ipynb", "cell_id": "c1", "new_source": "print(1)"])
        #expect(notebook.isComplete)
        #expect(notebook.text == "a.ipynb\nCellule c1 : replace\n+ print(1)")

        #expect(preview("Write", ["file_path": path, "content": ""]).text == "src/a.swift\nFichier vide")
        #expect(preview("Read", ["file_path": "/etc/hosts"]).text == "/etc/hosts")
        #expect(!preview("Edit", ["file_path": path]).isComplete)
    }

    @Test func theTokenOnlyTravelsEncrypted() throws {
        #expect(ClaudePhone.isSecure(try #require(URL(string: "https://ntfy.sh/x"))))
        #expect(!ClaudePhone.isSecure(try #require(URL(string: "http://192.168.1.5/x"))))
        #expect(ClaudePhone.randomCode().count == 32)
        #expect(ClaudePhone.randomCode() != ClaudePhone.randomCode())
    }

    @Test func anUnknownCodeDecidesNothing() {
        let monitor = ClaudeCodeMonitor(listens: false)
        let phone = ClaudePhone(claudeCode: monitor, settings: AppSettings())
        monitor.handlePermission(
            ["session_id": "s", "cwd": "/tmp/p", "tool_name": "Bash", "tool_input": ["command": "npm test"]], reply: testReply())
        phone.receive(#"{"event":"message","message":"allow"}"#)
        phone.receive("illisible")
        #expect(monitor.permissions.count == 1)
    }
}

/// Faux serveur ntfy : sujets protégés par un jeton, et un téléphone qui touche un bouton.
private final class FakeNtfy: URLProtocol {
    nonisolated(unsafe) static var isProtected = true
    nonisolated(unsafe) static var tapped = ""
    nonisolated(unsafe) static var published: [String: Any] = [:]
    /// Le jeton de réponse peut aussi lire (mauvais réglage).
    nonisolated(unsafe) static var replyTokenReads = false
    /// Le sujet de réponse est ouvert à tous en écriture.
    nonisolated(unsafe) static var openReplies = false
    private static let lock = NSLock()

    static func reset(protected: Bool, tapped: String, replyTokenReads: Bool = false, openReplies: Bool = false) {
        lock.withLock {
            self.replyTokenReads = replyTokenReads
            self.openReplies = openReplies
            isProtected = protected
            self.tapped = tapped
            published = [:]
        }
    }
    static var labels: [String] {
        lock.withLock { (published["actions"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String } }
    }
    static var codes: [String] {
        lock.withLock { (published["actions"] as? [[String: Any]] ?? []).compactMap { $0["body"] as? String } }
    }
    static var headers: [[String: String]] {
        lock.withLock { (published["actions"] as? [[String: Any]] ?? []).compactMap { $0["headers"] as? [String: String] } }
    }
    static var message: String? { lock.withLock { published["message"] as? String } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let authorization = request.value(forHTTPHeaderField: "Authorization")
        let isReply = request.httpMethod == "POST" && url.path().hasSuffix("-reponse")
        var status = 200
        var body = Data("{}\n".utf8)
        Self.lock.withLock {
            let authorized =
                authorization == "Bearer jeton" || (authorization == "Bearer reponse" && (isReply || Self.replyTokenReads))
                || (isReply && Self.openReplies)
            if Self.isProtected, !authorized {
                status = 403
            } else if isReply {
                // Écriture d'essai de la vérification.
            } else if request.httpMethod == "POST", let stream = request.httpBodyStream {
                stream.open()
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
                Self.published = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            } else if url.path().hasSuffix("/json") {
                let actions = Self.published["actions"] as? [[String: Any]] ?? []
                let code = actions.first { $0["label"] as? String == Self.tapped }?["body"] as? String ?? "inconnu"
                body = Data("{\"event\":\"open\"}\n{\"event\":\"message\",\"message\":\"\(code)\"}\n".utf8)
            }
        }
        client?.urlProtocol(
            self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// De la demande de Claude au bouton touché sur le téléphone.
@MainActor
@Suite(.serialized)
struct ClaudePhoneApprovalTests {
    private let monitor = ClaudeCodeMonitor(listens: false)

    private func phone(replyToken: String? = "reponse") -> ClaudePhone {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeNtfy.self]
        let phone = ClaudePhone(
            claudeCode: monitor, settings: AppSettings(), session: URLSession(configuration: configuration), token: "jeton",
            replyToken: replyToken)
        phone.configuration = { .init(server: "https://ntfy.invalid", topic: "sujet", notifies: true, approves: true) }
        phone.isAway = true
        return phone
    }

    private func ask(_ command: String) {
        monitor.handlePermission(
            ["session_id": "s", "cwd": "/tmp/p", "tool_name": "Bash", "tool_input": ["command": command]], reply: testReply())
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    @Test(arguments: ["Autoriser", "Refuser"])
    func aTapOnThePhoneAnswersClaude(label: String) async {
        FakeNtfy.reset(protected: true, tapped: label)
        ask("npm test")
        let phone = phone()
        phone.permissionsChanged()
        await wait { monitor.permissions.isEmpty }
        #expect(phone.protection == .protected)
        #expect(FakeNtfy.labels == ["Autoriser", "Refuser"])
        #expect(FakeNtfy.message == "npm test")
        #expect(FakeNtfy.headers == Array(repeating: ["Authorization": "Bearer reponse"], count: 2))
        #expect(monitor.permissions.isEmpty)
    }

    @Test func aRiskyCommandCanOnlyBeRefused() async {
        FakeNtfy.reset(protected: true, tapped: "Autoriser")
        ask("git push")
        let phone = phone()
        phone.permissionsChanged()
        await wait { FakeNtfy.message != nil }
        #expect(FakeNtfy.labels == ["Refuser"])
        #expect(monitor.permissions.count == 1)
    }

    @Test func anOpenReplyTopicNeedsNoToken() async {
        FakeNtfy.reset(protected: true, tapped: "Autoriser", openReplies: true)
        ask("npm test")
        let phone = phone(replyToken: nil)
        phone.permissionsChanged()
        await wait { monitor.permissions.isEmpty }
        #expect(monitor.permissions.isEmpty)
        #expect(FakeNtfy.labels == ["Autoriser", "Refuser"])
        #expect(FakeNtfy.headers.isEmpty)
    }

    @Test(arguments: [nil, "reponse"])
    func aPhoneThatCannotOnlyWriteGetsNoButtons(replyToken: String?) async {
        // Sans jeton, il ne peut pas écrire ; avec celui-ci, il pourrait lire.
        FakeNtfy.reset(protected: true, tapped: "Autoriser", replyTokenReads: true)
        ask("npm test")
        let phone = phone(replyToken: replyToken)
        phone.permissionsChanged()
        await wait { FakeNtfy.message != nil }
        #expect(phone.protection != .protected)
        #expect(FakeNtfy.labels.isEmpty)
        #expect(monitor.permissions.count == 1)
    }

    @Test(arguments: [true, false])
    func sentButtonsDieWithTheOption(byRevoking: Bool) async throws {
        FakeNtfy.reset(protected: true, tapped: "aucun")
        ask("npm test")
        let phone = phone()
        phone.permissionsChanged()
        await wait { FakeNtfy.message != nil }
        let code = try #require(FakeNtfy.codes.first)
        if byRevoking {
            phone.revoke()
        } else {
            phone.configuration = { .init(server: "https://ntfy.invalid", topic: "sujet", notifies: true, approves: false) }
        }
        phone.receive("{\"event\":\"message\",\"message\":\"\(code)\"}")
        #expect(monitor.permissions.count == 1)
    }

    @Test func aPublicTopicGetsNoButtons() async {
        FakeNtfy.reset(protected: false, tapped: "Autoriser")
        ask("npm test")
        let phone = phone()
        phone.permissionsChanged()
        await wait { FakeNtfy.message != nil }
        #expect(phone.protection == .open)
        #expect(FakeNtfy.labels.isEmpty)
        #expect(monitor.permissions.count == 1)
    }
}
