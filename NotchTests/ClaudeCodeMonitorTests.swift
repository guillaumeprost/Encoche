import Foundation
import Network
import Testing

@testable import Encoche

/// Événements des hooks Claude Code : état des sessions, notifications et demandes de permission.
@MainActor
struct ClaudeCodeMonitorTests {
    private let monitor: ClaudeCodeMonitor
    private let alerts = AlertCenter(historyURL: nil)

    init() {
        monitor = ClaudeCodeMonitor(listens: false)
        monitor.alerts = alerts
        monitor.isSessionAppInFront = { _ in false }
        monitor.isConversationShown = { _, _ in true }
    }

    private func send(_ name: String, session: String = "s1", cwd: String = "/p/Encoche", _ extra: [String: Any] = [:]) {
        var event: [String: Any] = ["hook_event_name": name, "session_id": session, "cwd": cwd]
        event.merge(extra) { $1 }
        monitor.handle(event)
    }

    private func state(of id: String = "s1") -> ClaudeCodeSession.State? {
        monitor.sessions.first { $0.id == id }?.state
    }

    /// Attend la notification de fin de tâche, postée après la lecture de la transcription.
    private func waitForAlert() async throws {
        for _ in 0..<50 where alerts.current == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func toolUseShowsWhatClaudeDoes() {
        send("PreToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/a/HomeView.swift"]])
        #expect(state() == .working)
        #expect(monitor.sessions.first?.detail == "Modifie HomeView.swift")
        #expect(monitor.sessions.first?.projectName == "Encoche")
        #expect(monitor.workingSession?.id == "s1")
    }

    @Test func waitingAlertIsRemovedWhenTheSessionResumes() {
        send("PreToolUse", ["tool_name": "Bash"])
        send("Notification", ["message": "Claude needs your permission"])
        #expect(state() == .waiting)
        #expect(monitor.needsAttention)
        #expect(alerts.current?.title == "Encoche t'attend")

        send("PreToolUse", ["tool_name": "Bash"])
        #expect(state() == .working)
        #expect(alerts.current == nil)
    }

    @Test func idleReminderIsNotAnAlert() {
        send("Notification", ["message": "Claude is waiting for your input", "notification_type": "idle_prompt"])
        #expect(alerts.current == nil)
    }

    @Test func noAlertWhileTheSessionAppIsInFront() {
        monitor.isSessionAppInFront = { _ in true }
        send("Notification", ["message": "Besoin de toi"])
        #expect(state() == .waiting)
        #expect(alerts.current == nil)
    }

    @Test func stopAnnouncesTheEndOfTheTask() async throws {
        send("UserPromptSubmit", ["prompt": "  Fais le ménage  "])
        #expect(monitor.sessions.first?.prompt == "Fais le ménage")
        send("Stop", ["last_assistant_message": "**C'est fait** !"])
        #expect(state() == .done)
        try await waitForAlert()
        #expect(alerts.current?.title == "Terminé · Encoche")
        #expect(alerts.current?.body == "C'est fait !")
    }

    @Test func suggestedRepliesBecomeButtonsUntilYouAnswer() async throws {
        send(
            "PreToolUse",
            [
                "tool_name": "mcp__ccd_turn__wrap_up",
                "tool_input": [
                    "ask": "On publie ?", "actions": [["label": "Oui"], ["label": "Non"]],
                ],
            ])
        send("Stop")
        try await waitForAlert()
        #expect(alerts.current?.title == "Encoche te demande")
        #expect(alerts.current?.buttons.map(\.label) == ["Plus tard", "Oui", "Non"])

        // Réponse donnée directement dans Claude.
        send("UserPromptSubmit", ["prompt": "Oui"])
        #expect(alerts.current == nil)
        #expect(monitor.sessions.first?.choices == nil)
    }

    @Test func noEndAlertWhenTheSessionAlreadyResumed() async throws {
        send("Stop")
        send("UserPromptSubmit", ["prompt": "Autre chose"])
        try await Task.sleep(for: .milliseconds(200))
        #expect(alerts.current == nil)
    }

    @Test func sessionEndKeepsTheSessionAsInactive() {
        send("PreToolUse", ["tool_name": "Bash", "_claude_pid": pid_t(1234)])
        #expect(monitor.sessions.first?.pid == 1234)
        send("SessionEnd")
        #expect(state() == .inactive)
        #expect(monitor.sessions.first?.pid == nil)
    }

    @Test func onlyRecentInactiveSessionsAreKept() {
        for index in 0..<7 {
            send("PreToolUse", session: "s\(index)", ["tool_name": "Bash"])
            send("SessionEnd", session: "s\(index)")
        }
        send("PreToolUse", session: "live", ["tool_name": "Bash"])
        #expect(monitor.sessions.count == ClaudeCodeMonitor.recentLimit)
        #expect(monitor.sessions.contains { $0.id == "live" })
        #expect(monitor.sortedSessions.last?.state == .inactive)
    }

    @Test func quickQuestionsAreNotListed() {
        send("PreToolUse", cwd: ClaudeAsk.workingDirectory.path, ["tool_name": "Bash"])
        #expect(monitor.sessions.isEmpty)
    }

    @Test func waitingSessionsComeFirst() {
        send("PreToolUse", session: "a", ["tool_name": "Bash"])
        send("Notification", session: "b", ["message": "?"])
        send("PreToolUse", session: "c", ["tool_name": "Bash"])
        #expect(monitor.sortedSessions.map(\.id) == ["b", "c", "a"])
        #expect(monitor.waitingCount == 1)
    }

    // MARK: - Permissions

    private func askPermission(
        _ tool: String = "Bash", input: [String: Any] = ["command": "rm -rf build"],
        suggestions: [[String: Any]] = []
    ) {
        monitor.handlePermission(
            [
                "session_id": "s1", "cwd": "/p/Encoche", "tool_name": tool, "tool_input": input,
                "permission_suggestions": suggestions,
            ], reply: testReply())
    }

    @Test func permissionRequestWaitsForYourDecision() {
        askPermission(suggestions: [["type": "addRules"]])
        #expect(state() == .waiting)
        #expect(monitor.permission(for: "s1") != nil)
        #expect(alerts.current?.title == "Encoche demande : Bash")
        #expect(alerts.current?.buttons.map(\.label) == ["Refuser", "Terminal", "Toujours", "Autoriser"])

        let permission = try! #require(monitor.permission(for: "s1"))
        monitor.decide(permission, .allow)
        #expect(monitor.permissions.isEmpty)
        #expect(alerts.current == nil)
        #expect(state() == .working)
    }

    @Test func permissionAnsweredElsewhereIsWithdrawn() {
        askPermission()
        #expect(alerts.current?.buttons.map(\.label) == ["Refuser", "Terminal", "Autoriser"])
        send("PostToolUse", ["tool_name": "Bash"])
        #expect(monitor.permissions.isEmpty)
        #expect(alerts.current == nil)
    }

    @Test func singleQuestionGetsOneButtonPerAnswer() {
        askPermission(
            "AskUserQuestion",
            input: [
                "questions": [
                    [
                        "question": "Laquelle ?", "options": [["label": "A"], ["label": "B"]],
                    ]
                ]
            ])
        #expect(alerts.current?.title == "Encoche te demande")
        #expect(alerts.current?.body == "Laquelle ?")
        #expect(alerts.current?.buttons.map(\.label) == ["Autre…", "A", "B"])
    }

    @Test func terminalChoiceKeepsTheSessionWaiting() {
        askPermission()
        let permission = try! #require(monitor.permission(for: "s1"))
        monitor.decide(permission, .terminal)
        #expect(monitor.permissions.isEmpty)
        #expect(state() == .waiting)
    }

    // MARK: - Questions

    private static let twoQuestions: [String: Any] = [
        "questions": [
            ["question": "Laquelle ?", "options": [["label": "A"], ["label": "B"]]],
            ["question": "Lesquelles ?", "multiSelect": true, "options": [["label": "C"], ["label": "D"], ["label": "E"]]],
        ]
    ]

    private func press(_ label: String) throws {
        alerts.press(try #require(alerts.current?.buttons.first { $0.label == label }))
    }

    /// La réponse choisie dans la notification arrive à Claude Code par le hook, sans passer par son app.
    @Test func answersReachClaudeCodeThroughTheHook() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let monitor = self.monitor
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated {
                connection.start(queue: .main)
                monitor.handlePermission(
                    [
                        "session_id": "s1", "cwd": "/p/Encoche", "tool_name": "AskUserQuestion", "tool_input": Self.twoQuestions,
                    ], reply: HookReply(connection: connection))
            }
        }
        listener.start(queue: .main)
        defer { listener.cancel() }
        for _ in 0..<100 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let port = try #require(listener.port).rawValue
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/"))
        async let response = URLSession.shared.data(from: url)
        for _ in 0..<200 where alerts.current == nil { try await Task.sleep(for: .milliseconds(10)) }

        #expect(alerts.current?.body == "Laquelle ?")
        #expect(alerts.current?.source == "1/2")
        try press("B")
        // Question suivante, dans la même notification.
        #expect(alerts.current?.body == "Lesquelles ?")
        #expect(alerts.current?.buttons.map(\.label) == ["Autre…", "C", "D", "E"])
        try press("E")
        try press("C")
        #expect(alerts.current?.buttons.map(\.label) == ["Autre…", "✓ C", "D", "✓ E", "Valider"])
        #expect(monitor.permissions.count == 1)
        try press("Valider")
        #expect(alerts.current == nil)
        #expect(monitor.permissions.isEmpty)
        #expect(state() == .working)

        let data = try await response.0
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let decision = try #require((json["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any])
        #expect(decision["behavior"] as? String == "allow")
        let input = try #require(decision["updatedInput"] as? [String: Any])
        #expect(input["answers"] as? [String: String] == ["Laquelle ?": "B", "Lesquelles ?": "C, E"])
        #expect((input["questions"] as? [Any])?.count == 2)
    }

    /// L'app Claude est devant, mais sur une autre conversation : la question s'affiche.
    @Test func questionShowsWhenAnotherConversationIsOnScreen() async throws {
        monitor.isSessionAppInFront = { _ in true }
        monitor.isConversationShown = { _, _ in false }
        askPermission("AskUserQuestion", input: Self.twoQuestions)
        try await waitForAlert()
        #expect(alerts.current?.body == "Laquelle ?")
    }

    /// Sa conversation est à l'écran : pas de doublon, jusqu'à ce que tu la quittes.
    @Test func questionOnScreenShowsOnceYouLeave() async throws {
        monitor.isSessionAppInFront = { _ in true }
        askPermission("AskUserQuestion", input: Self.twoQuestions)
        try await Task.sleep(for: .milliseconds(200))
        #expect(alerts.current == nil)
        monitor.isSessionAppInFront = { _ in false }
        for _ in 0..<150 where alerts.current == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(alerts.current?.body == "Laquelle ?")
    }

    @Test func longAnswersWrapOntoSeveralRows() {
        var alert = NotchAlert(icon: .symbol("x", .blue), source: "", title: "")
        alert.buttons = ["Autre…", "A", "B"].map { .init(label: $0, role: .normal) {} }
        #expect(alert.buttonRows.count == 1)
        alert.buttons = ["Autre…", "Refaire toute la page d'accueil", "Garder la version actuelle", "Attendre la prochaine version"]
            .map { .init(label: $0, role: .normal) {} }
        #expect(alert.buttonRows.count > 1)
        #expect(alert.buttonRows.flatMap { $0 }.map(\.id) == alert.buttons.map(\.id))
    }

    // MARK: - Sessions sans nouvelles

    @Test func clickOpensTheSessionAppOrTheNotch() async throws {
        var revealed: [pid_t] = []
        var opened: [String] = []
        monitor.revealSession = { pid, _, _ in
            revealed.append(pid)
            return true
        }
        monitor.openInNotch = { opened.append($0) }

        send("PreToolUse", ["tool_name": "Bash", "_claude_pid": Int32(4242)])
        monitor.focus("s1")
        for _ in 0..<50 where revealed.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(revealed == [4242])
        #expect(opened.isEmpty)

        // App introuvable : la session s'ouvre dans l'encoche.
        monitor.revealSession = { _, _, _ in false }
        monitor.focus("s1")
        for _ in 0..<50 where opened.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(opened == ["s1"])

        // Session fermée : directement dans l'encoche.
        send("SessionEnd", session: "s1")
        monitor.focus("s1")
        #expect(opened == ["s1", "s1"])
    }

    @Test func parallelAgentDoesNotCancelARequest() {
        send("PreToolUse", ["tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "rm -rf build"]])
        askPermission()
        // Un autre agent de la session continue de travailler.
        send("PreToolUse", ["tool_name": "Read", "tool_use_id": "t2", "tool_input": ["file_path": "/a"]])
        send("PostToolUse", ["tool_name": "Read", "tool_use_id": "t2", "tool_input": ["file_path": "/a"]])
        #expect(monitor.permission(for: "s1") != nil)
        #expect(state() == .waiting)
        // Le résultat de l'appel concerné : la demande a été tranchée dans le terminal.
        send("PostToolUse", ["tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "rm -rf build"]])
        #expect(monitor.permission(for: "s1") == nil)
    }

    @Test func otherRequestsKeepTheSessionWaiting() throws {
        askPermission()
        askPermission("Write", input: ["file_path": "/a", "content": "x"])
        monitor.decide(try #require(monitor.permissions.first), .allow)
        #expect(state() == .waiting)
        monitor.decide(try #require(monitor.permissions.first), .allow)
        #expect(state() == .working)
    }

    @Test func manualCompactEndsIdle() {
        send("PreCompact", ["trigger": "manual"])
        #expect(state() == .working)
        send("SessionStart", ["source": "compact"])
        #expect(state() == .idle)
    }

    @Test func lostStopIsCaughtInTheTranscript() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try #"{"type":"assistant","message":{"content":[{"type":"text","text":"Voilà, c'est fait."}]}}"#
            .write(to: file, atomically: true, encoding: .utf8)
        send("UserPromptSubmit", ["prompt": "Fais ça", "transcript_path": file.path])
        await monitor.checkSessions(now: Date().addingTimeInterval(30))
        #expect(state() == .working)
        await monitor.checkSessions(now: Date().addingTimeInterval(120))
        #expect(state() == .done)
    }

    @Test func withdrawnPermissionStopsWaiting() async throws {
        let reply = testReply()
        monitor.handlePermission(
            ["session_id": "s1", "cwd": "/p/Encoche", "tool_name": "Bash", "tool_input": ["command": "ls"]], reply: reply)
        #expect(state() == .waiting)
        // Claude Code ferme la connexion (réponse dans le terminal, Échap…).
        reply.onClosed?()
        #expect(state() == .working)
        #expect(monitor.permission(for: "s1") == nil)
    }

    @Test func closedTerminalMakesTheSessionInactive() async {
        send("PreToolUse", ["tool_name": "Bash", "_claude_pid": Int32(4242)])
        monitor.isProcessAlive = { _ in false }
        // Événement tout juste reçu : on attend encore.
        await monitor.checkSessions()
        #expect(state() == .working)
        await monitor.checkSessions(now: Date().addingTimeInterval(120))
        #expect(state() == .inactive)
        #expect(monitor.workingSession == nil)
    }

    @Test func interruptedSessionStopsWorking() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
            .write(to: file, atomically: true, encoding: .utf8)
        send("UserPromptSubmit", ["prompt": "Fais ça", "transcript_path": file.path])
        #expect(monitor.sessions.first?.workStartedAt != nil)

        await monitor.checkSessions(now: Date().addingTimeInterval(30))
        #expect(state() == .idle)
        #expect(monitor.sessions.first?.detail == "Interrompue")
        #expect(monitor.sessions.first?.workStartedAt == nil)
    }

    @Test func compactionShowsAndKeepsWorking() {
        send("UserPromptSubmit", ["prompt": "Go"])
        send("PreCompact")
        #expect(monitor.sessions.first?.detail == ClaudeActivity.compacting)
        send("SessionStart", ["source": "compact"])
        #expect(state() == .working)
        #expect(monitor.sessions.first?.detail == nil)
    }

    @Test func backgroundAgentEndsWithSubagentStop() {
        let input: [String: Any] = ["description": "Fouille", "run_in_background": true]
        send("PreToolUse", ["tool_name": "Agent", "tool_use_id": "t1", "tool_input": input])
        send("PostToolUse", ["tool_name": "Agent", "tool_use_id": "t1", "tool_input": input])
        #expect(monitor.sessions.first?.agents.first?.isRunning == true)
        send("SubagentStop")
        #expect(monitor.sessions.first?.agents.first?.isRunning == false)
    }

    @Test func parallelSessionsAreCounted() {
        send("PreToolUse", session: "a", ["tool_name": "Bash"])
        send("PreToolUse", session: "b", ["tool_name": "Bash"])
        #expect(monitor.workingCount == 2)
    }

    @Test func quotaAlertsOncePerThreshold() {
        let quota = ClaudeQuota()
        quota.alerts = alerts
        let reset = Date().addingTimeInterval(3600)
        quota.set(fiveHour: .init(used: 0.82, resetsAt: reset), week: nil)
        quota.checkThresholds()
        #expect(alerts.current?.title == "Quota de 5 heures presque atteint")
        alerts.dismiss()
        quota.checkThresholds()
        #expect(alerts.current == nil)
        quota.set(fiveHour: .init(used: 0.96, resetsAt: reset), week: nil)
        quota.checkThresholds()
        #expect(alerts.current != nil)
    }
}

/// Lecture des transcriptions par morceaux.
struct ClaudeUsageReadingTests {
    @Test(arguments: [1, 3, 7, 1000])
    func readsOnlyCompleteLinesWhateverTheChunk(size: Int) throws {
        let folder = TemporaryFolder()
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let url = folder.file("t.jsonl")
        try Data("un\ndeux\n\ntrois\nen cours".utf8).write(to: url)
        var read = Data()
        #expect(ClaudeUsage.readLines(of: url, chunkSize: size) { read.append($0) } == 15)
        #expect(String(decoding: read, as: UTF8.self) == "un\ndeux\n\ntrois\n")
        // La suite reprend là où on s'est arrêté.
        try Data("un\ndeux\n\ntrois\nen cours\n".utf8).write(to: url)
        read = Data()
        #expect(ClaudeUsage.readLines(of: url, from: 15, chunkSize: size) { read.append($0) } == 9)
        #expect(String(decoding: read, as: UTF8.self) == "en cours\n")
    }
}

/// Lecture des requêtes HTTP envoyées par les hooks.
struct HookServerTests {
    private func request(_ body: String, path: String = "/claude-code", method: String = "POST", length: Int? = nil) -> Data {
        let size = length ?? body.utf8.count
        return Data("\(method) \(path) HTTP/1.1\r\nHost: x\r\nX-Claude-PID: 42\r\nContent-Length: \(size)\r\n\r\n\(body)".utf8)
    }

    @Test func completeRequest() throws {
        let (path, headers, body) = try #require(HookServer.parse(request(#"{"a":1}"#)))
        #expect(path == "/claude-code")
        #expect(headers[HookServer.pidHeader.lowercased()] == "42")
        #expect(String(decoding: body, as: UTF8.self) == #"{"a":1}"#)
    }

    @Test func readsAnyContentLengthWithoutCrashing() throws {
        for value in ["-5", "", ":", "abc"] {
            let raw = Data("POST /claude-code HTTP/1.1\r\nContent-Length: \(value)\r\n\r\n".utf8)
            #expect(try #require(HookServer.parse(raw)).2.isEmpty)
        }
        #expect(HookServer.parse(Data("POST /claude-code HTTP/1.1\r\ncontent-length:4\r\n\r\n{".utf8)) == nil)
    }

    @Test func waitsForTheWholeBody() {
        #expect(HookServer.parse(request("{", length: 10)) == nil)
        #expect(HookServer.parse(Data("POST /claude-code HTTP/1.1\r\nContent-Length: 2".utf8)) == nil)
    }

    @Test func ignoresOtherMethods() throws {
        let (path, _, body) = try #require(HookServer.parse(request("", method: "GET")))
        #expect(path.isEmpty)
        #expect(body.isEmpty)
    }
}

/// Contenu des notifications Claude.
@MainActor
struct ClaudeAlertsTests {
    private func session(title: String? = nil, choices: ClaudeCodeSession.Choices? = nil) -> ClaudeCodeSession {
        var session = ClaudeCodeSession(id: "s", cwd: "/p/Encoche", state: .done, detail: nil, updatedAt: .now)
        session.title = title
        session.choices = choices
        return session
    }

    @Test func doneUsesTheSessionTitle() {
        let alert = ClaudeAlerts.done(session(title: "Ménage"), reply: "## Fait", choose: { _ in }, focus: {}, open: {})
        #expect(alert.title == "Terminé · Ménage")
        #expect(alert.body == "Fait")
        #expect(alert.source == "Encoche")
        #expect(alert.buttons.isEmpty)
    }

    @Test func doneOffersAtMostThreeReplies() {
        var chosen: String?
        let choices = ClaudeCodeSession.Choices(question: "Laquelle ?", options: ["A", "B", "C", "D"])
        let alert = ClaudeAlerts.done(session(choices: choices), reply: nil, choose: { chosen = $0 }, focus: {}, open: {})
        #expect(alert.title == "Encoche te demande")
        #expect(alert.buttons.map(\.label) == ["Plus tard", "A", "B", "C"])
        alert.buttons[2].action()
        #expect(chosen == "B")
    }

    @Test func permissionButtonsDecide() throws {
        var decisions: [PendingPermission.Decision] = []
        var opened = false
        let permission = PendingPermission(
            sessionID: "s", projectName: "Encoche", toolName: "Bash", summary: "ls", suggestions: [],
            reply: testReply())
        let alert = ClaudeAlerts.permission(
            permission, decide: { decisions.append($0) }, focus: {}, open: { opened = true })
        for button in alert.buttons { button.action() }
        #expect(decisions == [.deny, .terminal, .allow])
        // Un clic sur la demande l'ouvre dans l'encoche.
        if case .run(let block) = alert.action { block() }
        #expect(opened)
    }

    @Test func permissionOffersAnAlwaysRuleOfItsOwn() {
        let permission = PendingPermission(
            sessionID: "s", projectName: "Encoche", toolName: "Bash", summary: "npm test", suggestions: [],
            input: ["command": "npm test"], reply: testReply())
        #expect(permission.canAllowAlways)
        #expect(permission.alwaysDescription == "Bash(npm test:*)")
        let alert = ClaudeAlerts.permission(permission, decide: { _ in }, focus: {}, open: {})
        #expect(alert.buttons.map(\.label) == ["Refuser", "Terminal", "Toujours", "Autoriser"])
        #expect(alert.body == "npm test\nToujours : Bash(npm test:*)")
    }
}
