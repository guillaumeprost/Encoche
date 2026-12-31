import AppKit

/// Envoie une réponse à une session Claude Code, depuis l'encoche.
///
/// - Terminal et iTerm : le texte est tapé dans l'onglet de la session (retrouvé par son
///   terminal, `ttys…`), puis envoyé.
/// - Ghostty : pareil, sans changer de fenêtre (comme iTerm).
/// - App Claude : la réponse part en arrière-plan (`ClaudeAppBackground`) ; à défaut, la conversation
///   est ouverte au premier plan et le texte écrit dans son champ par l'Accessibilité.
/// Une fois la réponse envoyée, l'app où tu étais repasse devant.
/// - Autres apps (VS Code, Warp…) : rien ne permet de viser la bonne conversation à coup
///   sûr. L'app passe au premier plan et le texte est collé, sans l'envoyer.
@MainActor
enum ClaudeReply {
    enum Outcome: Equatable {
        case sent(app: String)
        case pasted(app: String)
        case failed(String)
    }

    private static let terminalID = SessionTerminal.terminal.bundleID
    static let claudeAppID = AppPresence.claude
    private nonisolated static let iTermID = SessionTerminal.iTerm.bundleID
    private static let ghosttyID = SessionTerminal.ghostty.bundleID

    /// `sessionTitle` (titre de la session dans l'app Claude) permet d'y viser la bonne conversation.
    /// `cliID` : identifiant de la session, pour lui répondre sans mettre l'app Claude devant.
    /// `asChoice` : la réponse est un choix proposé : dans l'app Claude, on clique sur le bouton de ce
    /// libellé. Jamais pour un texte libre.
    /// `onlyIfCertain` (envoi automatique) : échoue au lieu de coller un texte que personne ne validera.
    static func send(
        _ text: String, toProcess pid: pid_t, sessionTitle: String? = nil, cliID: String? = nil, asChoice: Bool = false,
        onlyIfCertain: Bool = false
    ) async -> Outcome {
        let front = NSWorkspace.shared.frontmostApplication
        let outcome = await deliver(
            text, toProcess: pid, sessionTitle: sessionTitle, cliID: cliID, asChoice: asChoice, onlyIfCertain: onlyIfCertain)
        // Collé sans être envoyé : tu dois encore valider, l'app reste devant.
        if case .sent = outcome { await ClaudeAppBackground.giveBackFocus(to: front) }
        return outcome
    }

    private static func deliver(
        _ text: String, toProcess pid: pid_t, sessionTitle: String?, cliID: String?, asChoice: Bool, onlyIfCertain: Bool
    ) async -> Outcome {
        let message = sanitized(text)
        guard !message.isEmpty else { return .failed(String(localized: "Message vide")) }
        guard let app = ProcessOwner.app(of: pid) else { return .failed(String(localized: "Session introuvable")) }
        let appName = app.localizedName ?? String(localized: "l'app")
        let tty = ProcessOwner.ttyPath(of: pid)

        // App Claude : en arrière-plan, dans la conversation reconnue à son identifiant.
        if app.bundleIdentifier == claudeAppID, let cliID,
            let localID = await Task.detached(operation: { ClaudeAppSessions.localID(forCLISession: cliID) }).value,
            await ClaudeAppBackground.send(
                message, to: localID, title: sessionTitle, asChoice: asChoice, keepingDraft: !onlyIfCertain,
                inAppWith: app.processIdentifier)
        {
            return .sent(app: appName)
        }

        switch (app.bundleIdentifier, tty) {
        case (iTermID, let tty?):
            // iTerm écrit directement dans la session, sans changer de fenêtre.
            let script = iTermScript(
                tty: tty,
                """
                tell s to write text "\(AppleScriptRunner.escape(message))" newline no
                delay 0.25
                tell s to write text ""
                """)
            return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
                ? .sent(app: appName) : .failed(String(localized: "Onglet iTerm introuvable"))

        case (ghosttyID, let tty?):
            // Ghostty écrit aussi dans la session, sans changer de fenêtre.
            let script = SessionTerminal.ghosttyScript(
                tty: tty,
                """
                input text "\(AppleScriptRunner.escape(message))" to t
                delay 0.25
                send key "enter" to t
                """)
            return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
                ? .sent(app: appName) : .failed(String(localized: "Onglet Ghostty introuvable"))

        case (terminalID, let tty?):
            // Terminal : on affiche le bon onglet, puis on colle et on valide.
            // Sans l'Accessibilité, macOS ignore les touches envoyées : le message se perdrait sans bruit.
            guard AXIsProcessTrusted() else { return .failed(String(localized: "Accessibilité non autorisée")) }
            guard await selectTerminalTab(tty: tty) else { return .failed(String(localized: "Onglet Terminal introuvable")) }
            try? await Task.sleep(for: .milliseconds(250))
            await paste(message, thenReturn: true, to: pid_t(app.processIdentifier))
            return .sent(app: appName)

        case (claudeAppID, _):
            // App Claude : on ouvre la conversation de la session, on écrit dans son champ par
            // l'Accessibilité, puis Entrée. Sans pouvoir vérifier la conversation, on colle sans envoyer.
            let appPID = pid_t(app.processIdentifier)
            // Au premier plan d'abord : sur un autre bureau, ses fenêtres sont invisibles pour l'Accessibilité.
            guard app.activate() else { return .failed(String(localized: "Impossible d'ouvrir \(appName)")) }
            try? await Task.sleep(for: .milliseconds(500))
            await Task.detached { raiseMainWindow(ofAppWith: appPID) }.value
            let typed = await Task.detached {
                typeInComposer(message, inAppWith: appPID, conversation: sessionTitle, keepingDraft: !onlyIfCertain)
            }.value
            guard typed else {
                if onlyIfCertain { return .failed(String(localized: "Conversation introuvable dans \(appName)")) }
                await paste(message, thenReturn: false, to: appPID)
                return .pasted(app: appName)
            }
            try? await Task.sleep(for: .milliseconds(200))
            AX.press(key: 36, flags: [], to: appPID) // Entrée
            // Que l'app prenne la touche avant de rendre la main.
            try? await Task.sleep(for: .milliseconds(300))
            return .sent(app: appName)

        default:
            if onlyIfCertain { return .failed(String(localized: "Encoche ne peut pas envoyer seul dans \(appName)")) }
            guard app.activate() else { return .failed(String(localized: "Impossible d'ouvrir \(appName)")) }
            try? await Task.sleep(for: .milliseconds(350))
            await paste(message, thenReturn: false, to: pid_t(app.processIdentifier))
            return .pasted(app: appName)
        }
    }

    /// Interrompt la session, comme Échap dans Claude Code : envoyé dans son onglet (iTerm, Ghostty,
    /// Terminal), sinon à son app (app Claude, autres terminaux) mise au premier plan.
    static func interrupt(process pid: pid_t, sessionTitle: String? = nil) async -> Outcome {
        guard let app = ProcessOwner.app(of: pid) else { return .failed(String(localized: "Session introuvable")) }
        let appName = app.localizedName ?? String(localized: "l'app")
        let appPID = pid_t(app.processIdentifier)
        let escape: CGKeyCode = 53
        switch (app.bundleIdentifier, ProcessOwner.ttyPath(of: pid)) {
        case (iTermID, let tty?):
            // iTerm : le caractère Échap écrit directement dans la session.
            let script = iTermScript(tty: tty, "tell s to write text (ASCII character 27) newline no")
            return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
                ? .sent(app: appName) : .failed(String(localized: "Onglet iTerm introuvable"))
        case (ghosttyID, let tty?):
            let script = SessionTerminal.ghosttyScript(tty: tty, "send key \"escape\" to t")
            return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
                ? .sent(app: appName) : .failed(String(localized: "Onglet Ghostty introuvable"))
        case (terminalID, let tty?):
            // Sans l'Accessibilité, macOS ignore les touches envoyées : le message se perdrait sans bruit.
            guard AXIsProcessTrusted() else { return .failed(String(localized: "Accessibilité non autorisée")) }
            guard await selectTerminalTab(tty: tty) else { return .failed(String(localized: "Onglet Terminal introuvable")) }
            try? await Task.sleep(for: .milliseconds(250))
            AX.press(key: escape, to: appPID)
            return .sent(app: appName)
        case (claudeAppID, _):
            guard app.activate() else { return .failed(String(localized: "Impossible d'ouvrir \(appName)")) }
            try? await Task.sleep(for: .milliseconds(400))
            await Task.detached { raiseMainWindow(ofAppWith: appPID) }.value
            AX.press(key: escape, to: appPID)
            return .sent(app: appName)
        default:
            guard app.activate() else { return .failed(String(localized: "Impossible d'ouvrir \(appName)")) }
            try? await Task.sleep(for: .milliseconds(300))
            AX.press(key: escape, to: appPID)
            return .sent(app: appName)
        }
    }

    /// Chemin tel qu'un glisser-déposer l'écrit dans un terminal (espaces et caractères spéciaux échappés).
    nonisolated static func terminalPath(_ url: URL) -> String {
        let special = CharacterSet(charactersIn: " \\'\"()[]{}&;!$`*?<>|#~")
        return url.path.unicodeScalars.map { special.contains($0) ? "\\" + String($0) : String($0) }.joined()
    }

    /// Ajoute des fichiers au message en cours de la session, sans l'envoyer : leur chemin dans un
    /// terminal (Claude Code les lira), une pièce jointe dans l'app Claude. Tu complètes et tu envoies.
    static func attach(_ urls: [URL], toProcess pid: pid_t, sessionTitle: String?, cliID: String?) async -> Outcome {
        guard !urls.isEmpty else { return .failed(String(localized: "Aucun fichier")) }
        guard let app = ProcessOwner.app(of: pid) else { return .failed(String(localized: "Session introuvable")) }
        let appName = app.localizedName ?? String(localized: "l'app")
        let paths = urls.map(terminalPath).joined(separator: " ") + " "

        switch (app.bundleIdentifier, ProcessOwner.ttyPath(of: pid)) {
        case (iTermID, let tty?):
            // iTerm écrit dans la session sans valider.
            let script = """
                tell application id "\(iTermID)"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if tty of s is "\(tty)" then
                                    tell w to select
                                    tell t to select
                                    tell s to select
                                    tell s to write text "\(AppleScriptRunner.escape(paths))" newline no
                                    activate
                                    return "ok"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return "missing"
                """
            return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
                ? .pasted(app: appName) : .failed(String(localized: "Onglet iTerm introuvable"))

        case (ghosttyID, let tty?):
            let script = SessionTerminal.ghosttyScript(
                tty: tty,
                """
                focus t
                input text "\(AppleScriptRunner.escape(paths))" to t
                """)
            return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
                ? .pasted(app: appName) : .failed(String(localized: "Onglet Ghostty introuvable"))

        case (claudeAppID, _):
            // Sa conversation à l'écran, puis les fichiers collés dans son champ : des pièces jointes.
            guard await reveal(process: pid, sessionTitle: sessionTitle, cliID: cliID) else {
                return .failed(String(localized: "Impossible d'ouvrir \(appName)"))
            }
            let appPID = pid_t(app.processIdentifier)
            try? await Task.sleep(for: .milliseconds(700))
            await Task.detached {
                if let composer = composer(inAppWith: appPID, conversation: sessionTitle) {
                    AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                }
            }.value
            await paste(files: urls, to: appPID)
            return .pasted(app: appName)

        default:
            // Terminal (sur le bon onglet) ou autre app : les chemins collés dans le message.
            guard await reveal(process: pid, sessionTitle: sessionTitle, cliID: cliID) else {
                return .failed(String(localized: "Impossible d'ouvrir \(appName)"))
            }
            try? await Task.sleep(for: .milliseconds(300))
            await paste(paths, thenReturn: false, to: pid_t(app.processIdentifier))
            return .pasted(app: appName)
        }
    }

    /// Met au premier plan l'app où tourne la session, sur son onglet (Terminal, iTerm) ou sa
    /// conversation (app Claude). `false` si l'app est introuvable.
    static func reveal(process pid: pid_t, sessionTitle: String?, cliID: String? = nil) async -> Bool {
        guard let app = ProcessOwner.app(of: pid) else { return false }
        let tty = ProcessOwner.ttyPath(of: pid)
        switch (app.bundleIdentifier, tty) {
        case (terminalID, let tty?):
            let script = """
                tell application id "\(terminalID)"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if tty of t is "\(tty)" then
                                set selected of t to true
                                set index of w to 1
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end tell
                return "missing"
                """
            if await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok" { return true }
        case (iTermID, let tty?):
            let script = """
                tell application id "\(iTermID)"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if tty of s is "\(tty)" then
                                    tell w to select
                                    tell t to select
                                    tell s to select
                                    activate
                                    return "ok"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return "missing"
                """
            if await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok" { return true }
        case (ghosttyID, let tty?):
            let script = SessionTerminal.ghosttyScript(tty: tty, "focus t")
            if await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok" { return true }
        case (claudeAppID, _):
            // Lien de l'app vers la conversation de la session : elle s'ouvre directement dessus.
            if let cliID,
                let localID = await Task.detached(operation: { ClaudeAppSessions.localID(forCLISession: cliID) }).value,
                let url = ClaudeAppSessions.url(forLocalSession: localID),
                (try? await NSWorkspace.shared.open(url, configuration: .init())) != nil
            {
                return true
            }
            await bringToFront(app)
            // Sinon, sa conversation par son titre (clic dans la barre latérale).
            let appPID = pid_t(app.processIdentifier)
            await Task.detached {
                raiseMainWindow(ofAppWith: appPID)
                _ = composer(inAppWith: appPID, conversation: sessionTitle)
            }.value
            return true
        default:
            break
        }
        await bringToFront(app)
        return true
    }

    /// Premier plan fiable depuis l'encoche : macOS peut ignorer `activate()` venant d'une app qui
    /// n'est pas active ; rouvrir l'app (déjà lancée) l'amène toujours devant.
    static func bringToFront(_ app: NSRunningApplication) async {
        guard let url = app.bundleURL else {
            app.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if (try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)) == nil {
            app.activate()
        }
    }

    /// Script iTerm qui lance `commands` (avec `s`, la session) dans la session de ce terminal.
    /// Il renvoie « ok » s'il l'a trouvée, « missing » sinon.
    nonisolated static func iTermScript(tty: String, _ commands: String) -> String {
        """
        tell application id "\(iTermID)"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(AppleScriptRunner.escape(tty))" then
        \(commands)
                            return "ok"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return "missing"
        """
    }

    /// Affiche, au premier plan, l'onglet Terminal de ce terminal.
    private static func selectTerminalTab(tty: String) async -> Bool {
        let script = """
            tell application id "\(terminalID)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(AppleScriptRunner.escape(tty))" then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok"
    }

    /// Commande shell qui ouvre Claude Code dans ce dossier avec ce premier message.
    nonisolated static func sessionCommand(prompt: String, in cwd: String, cli: URL?) -> String {
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let claude = cli.map { quoted($0.path) } ?? "claude"
        let message = sanitized(prompt)
        return "cd \(quoted(cwd)) && \(claude)" + (message.isEmpty ? "" : " \(quoted(message))")
    }

    /// Démarre une session Claude Code dans un nouvel onglet de ce terminal. Warp ne lance pas de
    /// commande à notre place : elle y est collée, à valider avec Entrée.
    static func startCodeSession(_ prompt: String, in cwd: String, cli: URL?, terminal: SessionTerminal) async -> Outcome {
        guard FileManager.default.fileExists(atPath: cwd) else { return .failed(String(localized: "Dossier introuvable")) }
        let command = sessionCommand(prompt: prompt, in: cwd, cli: cli)
        let failure = Outcome.failed(String(localized: "Impossible d'ouvrir \(terminal.name)"))
        let script: String
        switch terminal {
        case .terminal:
            script = """
                tell application id "\(terminalID)"
                    activate
                    do script "\(AppleScriptRunner.escape(command))"
                end tell
                return "ok"
                """
        case .iTerm:
            script = """
                tell application id "\(iTermID)"
                    activate
                    set w to (create window with default profile)
                    tell current session of w to write text "\(AppleScriptRunner.escape(command))"
                end tell
                return "ok"
                """
        case .ghostty:
            // Fermé, il met plus de temps à démarrer que le délai laissé à un script.
            guard await launch(terminal) else { return failure }
            script = SessionTerminal.ghosttyLaunchScript(command: command)
        case .warp:
            guard await launch(terminal), let url = SessionTerminal.warpURL(cwd: cwd),
                let app = try? await NSWorkspace.shared.open(url, configuration: .init())
            else { return failure }
            try? await Task.sleep(for: .seconds(1.5))
            await paste(command, thenReturn: false, to: app.processIdentifier)
            return .pasted(app: terminal.name)
        }
        return await AppleScriptRunner.run(script, cached: false)?.stringValue == "ok" ? .sent(app: terminal.name) : failure
    }

    /// Ouvre le terminal s'il est fermé, et lui laisse le temps de démarrer.
    private static func launch(_ terminal: SessionTerminal) async -> Bool {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: terminal.bundleID).isEmpty else { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminal.bundleID),
            (try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())) != nil
        else { return false }
        try? await Task.sleep(for: .seconds(2))
        return true
    }

    /// Démarre une nouvelle conversation dans l'app Claude, en mode Chat (pas Code), avec ce message.
    static func startNewConversation(_ text: String) async -> Outcome {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return .failed(String(localized: "Message vide")) }
        var app = NSRunningApplication.runningApplications(withBundleIdentifier: claudeAppID).first
        if app == nil {
            // App fermée : on l'ouvre et on lui laisse le temps de démarrer.
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeAppID) else {
                return .failed(String(localized: "App Claude introuvable"))
            }
            app = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            try? await Task.sleep(for: .seconds(3))
        }
        guard let app, app.activate() else { return .failed(String(localized: "Impossible d'ouvrir Claude")) }
        let appPID = pid_t(app.processIdentifier)
        try? await Task.sleep(for: .milliseconds(500))
        await Task.detached { raiseMainWindow(ofAppWith: appPID) }.value
        // Mode « Chat » d'abord : en mode Code, ⌘N ouvrirait une session de code.
        if await Task.detached(operation: { selectChatMode(inAppWith: appPID) }).value {
            try? await Task.sleep(for: .milliseconds(700))
        }
        AX.press(key: 45, flags: .maskCommand, to: appPID) // ⌘N
        try? await Task.sleep(for: .milliseconds(1200))

        let typed = await Task.detached { typeInVisibleComposer(message, inAppWith: appPID) }.value
        guard typed else {
            await paste(message, thenReturn: false, to: appPID)
            return .pasted(app: "Claude")
        }
        try? await Task.sleep(for: .milliseconds(200))
        AX.press(key: 36, flags: [], to: appPID) // Entrée
        return .sent(app: "Claude")
    }

    /// Clique sur le mode « Chat et Cowork » de l'app Claude. Renvoie `true` s'il a fallu changer.
    nonisolated static func selectChatMode(inAppWith appPID: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AX.app(appPID, manual: true)
        for _ in 0..<6 {
            // Le nom du mode est dans la description : le titre est vide.
            if let window = AX.mainWindow(of: app),
                let chat = AX.first(in: window, where: { AX.role($0) == "AXRadioButton" && AX.label(of: $0).hasPrefix("Chat") })
            {
                var selected: AnyObject?
                AXUIElementCopyAttributeValue(chat, kAXValueAttribute as CFString, &selected)
                if (selected as? Int) == 1 { return false }
                return AX.press(chat)
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    /// Écrit dans le champ vide de la conversation affichée (la nouvelle, après ⌘N), sans
    /// toucher au brouillon d'une autre conversation.
    nonisolated static func typeInVisibleComposer(_ text: String, inAppWith appPID: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AX.app(appPID, manual: true)
        for _ in 0..<10 {
            if let window = AX.mainWindow(of: app) {
                for area in AX.collect(in: window, where: { AX.role($0) == "AXWebArea" }).reversed() {
                    guard let field = AX.first(in: area, where: { AX.role($0) == "AXTextArea" }),
                        (AX.string(field, kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    else { continue }
                    AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                    return AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success
                }
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    /// La session tourne dans l'app Claude.
    static func isInClaudeApp(_ pid: pid_t) -> Bool {
        ProcessOwner.app(of: pid)?.bundleIdentifier == claudeAppID
    }

    // MARK: - Conversation dans l'app Claude

    /// Écrit le texte dans le champ de saisie de la conversation de la session (app Claude).
    /// `keepingDraft: false` : renonce s'il y a déjà un brouillon, plutôt que de l'envoyer avec le texte.
    nonisolated static func typeInComposer(
        _ text: String, inAppWith appPID: pid_t, conversation title: String?, keepingDraft: Bool = true
    ) -> Bool {
        guard let composer = composer(inAppWith: appPID, conversation: title) else { return false }
        AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        // On remplace la valeur du champ (en gardant un éventuel brouillon) : c'est ce que l'app
        // prend en compte, une insertion « comme une saisie » est ignorée.
        let draft = AX.string(composer, kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard draft.isEmpty || keepingDraft else { return false }
        let value = draft.isEmpty ? text : draft + " " + text
        return AXUIElementSetAttributeValue(composer, kAXValueAttribute as CFString, value as CFString) == .success
    }

    /// Fenêtre de l'app au premier plan et principale : c'est elle qui reçoit le clavier.
    nonisolated static func raiseMainWindow(ofAppWith appPID: pid_t) {
        let app = AX.app(appPID)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        guard let window = AX.mainWindow(of: app) else { return }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    /// Champ de saisie de la conversation de la session dans l'app Claude (au besoin en cliquant
    /// sur son entrée dans la barre latérale). `nil` si la bonne conversation n'a pas pu être vérifiée.
    nonisolated static func composer(inAppWith appPID: pid_t, conversation title: String?) -> AXUIElement? {
        guard AXIsProcessTrusted(), let title, !title.isEmpty else { return nil }
        let app = AX.app(appPID, manual: true)

        for attempt in 0..<10 {
            guard let window = AX.mainWindow(of: app) else {
                Thread.sleep(forTimeInterval: 0.2)
                continue
            }
            // La fenêtre contient plusieurs zones web : on prend celle de la conversation, reconnue
            // à son titre (« Titre - Claude Code ») ou, à défaut, à son en-tête.
            let webAreas = AX.collect(in: window) { AX.role($0) == "AXWebArea" }
            let conversation =
                webAreas.first { matchesConversation(shown: AX.label(of: $0), title: title) }
                ?? webAreas.first { area in
                    AX.first(in: area, where: { AX.role($0) == "AXHeading" && AX.string($0, kAXTitleAttribute) == title }) != nil
                }
            if let conversation {
                return AX.first(in: conversation, where: { AX.role($0) == "AXTextArea" })
            }
            // Autre conversation affichée : on clique une fois sur celle de la session.
            if attempt == 1,
                let entry = AX.first(
                    in: window,
                    where: {
                        // Lien « titre statut » ; bouton au titre exact dans les anciennes versions.
                        let role = AX.role($0)
                        return (role == "AXButton" && AX.label(of: $0) == title)
                            || (role == "AXLink" && AX.label(of: $0).hasPrefix(title)
                                && AX.first(in: $0, maxDepth: 6) { AX.string($0, kAXValueAttribute) == title } != nil)
                    })
            {
                AX.press(entry)
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return nil
    }

    /// La page affichée est-elle la conversation de la session ? (« Titre - Claude Code »)
    nonisolated static func matchesConversation(shown: String, title: String) -> Bool {
        shown == title || shown.hasPrefix(title + " - ")
    }

    // MARK: - Clavier

    /// Colle des fichiers (comme un ⌘V après les avoir copiés dans le Finder), presse-papier rétabli ensuite.
    private static func paste(files urls: [URL], to pid: pid_t) async {
        await withTemporaryPasteboard {
            let pasteboard = NSPasteboard.general
            pasteboard.writeObjects(urls as [NSURL])
            // Ignoré par l'historique du presse-papier d'Encoche.
            pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
            AX.press(key: 9, flags: .maskCommand, to: pid) // V
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Exécute `body` avec le presse-papier, puis remet ce qu'il contenait.
    private static func withTemporaryPasteboard(_ body: () async -> Void) async {
        let pasteboard = NSPasteboard.general
        let saved =
            pasteboard.pasteboardItems?.map { item in
                item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { result, type in
                    result[type] = item.data(forType: type)
                }
            } ?? []
        pasteboard.clearContents()
        await body()
        try? await Task.sleep(for: .milliseconds(300))
        pasteboard.clearContents()
        let restored = saved.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }

    /// Colle le texte avec ⌘V (le presse-papier est rétabli juste après), puis Entrée si demandé.
    /// Les touches sont envoyées à l'app visée (`pid`) : l'encoche, où l'on vient de taper,
    /// garde sinon le clavier et les recevrait.
    private static func paste(_ text: String, thenReturn: Bool, to pid: pid_t) async {
        await withTemporaryPasteboard {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            // Ignoré par l'historique du presse-papier d'Encoche.
            item.setString("", forType: .init("org.nspasteboard.ConcealedType"))
            NSPasteboard.general.writeObjects([item])

            AX.press(key: 9, flags: .maskCommand, to: pid) // V
            try? await Task.sleep(for: .milliseconds(300))
            if thenReturn { AX.press(key: 36, flags: [], to: pid) } // Entrée
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: - Outils

    /// Message sur une ligne : un retour à la ligne l'enverrait trop tôt dans un terminal, et un
    /// caractère de contrôle (⌃C, Échap…) y serait exécuté au lieu d'être écrit.
    nonisolated static func sanitized(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
            .trimmingCharacters(in: .whitespaces)
    }
}
