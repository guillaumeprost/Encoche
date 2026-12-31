import AppKit

/// Répond à une session de l'app Claude sans la mettre au premier plan.
///
/// La page affichée porte l'identifiant de sa session (`…/local_…`) : on vérifie que c'est la bonne
/// avant d'y toucher. Si une autre conversation est à l'écran, on ouvre celle de la session le temps
/// de répondre, puis on remet celle que tu lisais.
@MainActor
enum ClaudeAppBackground {
    /// `asChoice` : clique sur la réponse proposée de ce libellé, si elle est affichée.
    /// `keepingDraft: false` : renonce si la conversation contient un brouillon.
    /// Renvoie `false` si rien n'a été envoyé.
    static func send(
        _ text: String, to localID: String, title: String?, asChoice: Bool, keepingDraft: Bool, inAppWith appPID: pid_t
    ) async -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        let original = await Task.detached { shownSession(inAppWith: appPID) }.value

        var sent = false
        if await show(localID, title: title, inAppWith: appPID) {
            sent = await Task.detached {
                (asChoice && pressChoice(text, in: localID, inAppWith: appPID))
                    || write(text, in: localID, keepingDraft: keepingDraft, inAppWith: appPID)
            }.value
        }

        if let original, original.id != localID {
            // Le temps que l'app prenne la réponse en compte.
            try? await Task.sleep(for: .milliseconds(400))
            _ = await show(original.id, title: original.title, inAppWith: appPID)
        }
        await giveBackFocus(to: front)
        return sent
    }

    /// La conversation de cette session est celle affichée dans l'app Claude.
    nonisolated static func isShown(_ localID: String, inAppWith appPID: pid_t) -> Bool {
        page(of: localID, inAppWith: appPID) != nil
    }

    /// Remet devant l'app où tu étais, si une autre a pris sa place.
    static func giveBackFocus(to front: NSRunningApplication?) async {
        guard let front, !front.isTerminated,
            NSWorkspace.shared.frontmostApplication?.processIdentifier != front.processIdentifier
        else { return }
        await ClaudeReply.bringToFront(front)
    }

    /// Identifiant de session (`local_…`) dans l'adresse d'une page de l'app Claude.
    nonisolated static func sessionID(inPage url: URL?) -> String? {
        url?.pathComponents.last { $0.hasPrefix("local_") }
    }

    // MARK: - Conversation affichée

    /// Affiche la conversation, app en arrière-plan : son entrée dans la barre latérale, sinon son lien.
    private static func show(_ localID: String, title: String?, inAppWith appPID: pid_t) async -> Bool {
        let pressed = await Task.detached { () -> Bool in
            if page(of: localID, inAppWith: appPID) != nil { return true }
            guard let title, let row = sidebarRow(titled: title, inAppWith: appPID), AX.press(row) else { return false }
            return waitForPage(of: localID, inAppWith: appPID, attempts: 8)
        }.value
        if pressed { return true }

        // Entrée absente (groupe replié, titre en double…) : le lien de l'app.
        guard let url = ClaudeAppSessions.url(forLocalSession: localID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        guard (try? await NSWorkspace.shared.open(url, configuration: configuration)) != nil else { return false }
        return await Task.detached { waitForPage(of: localID, inAppWith: appPID, attempts: 20) }.value
    }

    private nonisolated static func waitForPage(of localID: String, inAppWith appPID: pid_t, attempts: Int) -> Bool {
        for _ in 0..<attempts {
            if page(of: localID, inAppWith: appPID) != nil { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return false
    }

    /// Fenêtres de l'app, y compris sur un autre bureau.
    private nonisolated static func windows(ofAppWith appPID: pid_t) -> [AXUIElement] {
        let visible = AX.elements(AX.app(appPID, manual: true), kAXWindowsAttribute)
        return visible.isEmpty ? AX.windowsOnAllSpaces(appPID) : visible
    }

    private nonisolated static func pages(inAppWith appPID: pid_t) -> [AXUIElement] {
        windows(ofAppWith: appPID).flatMap { window in AX.collect(in: window, maxDepth: 20) { AX.role($0) == "AXWebArea" } }
    }

    private nonisolated static func page(of localID: String, inAppWith appPID: pid_t) -> AXUIElement? {
        pages(inAppWith: appPID).first { sessionID(inPage: AX.url($0)) == localID }
    }

    private nonisolated static func shownSession(inAppWith appPID: pid_t) -> (id: String, title: String)? {
        for page in pages(inAppWith: appPID) {
            guard let id = sessionID(inPage: AX.url(page)) else { continue }
            let label = AX.label(of: page)
            let suffix = " - Claude Code"
            return (id, label.hasSuffix(suffix) ? String(label.dropLast(suffix.count)) : label)
        }
        return nil
    }

    /// Entrée de la barre latérale : un lien « titre statut », dont un texte est le titre exact.
    private nonisolated static func sidebarRow(titled title: String, inAppWith appPID: pid_t) -> AXUIElement? {
        for window in windows(ofAppWith: appPID) {
            let row = AX.first(in: window) { element in
                AX.role(element) == "AXLink" && AX.label(of: element).hasPrefix(title)
                    && AX.first(in: element, maxDepth: 6) { AX.string($0, kAXValueAttribute) == title } != nil
            }
            if let row { return row }
        }
        return nil
    }

    // MARK: - Réponse

    /// Clique sur la réponse proposée (le bouton le plus récent de ce libellé exact).
    private nonisolated static func pressChoice(_ label: String, in localID: String, inAppWith appPID: pid_t) -> Bool {
        for _ in 0..<8 {
            // Relue à chaque essai : la conversation finit peut-être de s'afficher.
            if let page = page(of: localID, inAppWith: appPID),
                let button = AX.collect(in: page, maxDepth: 60, where: { AX.role($0) == "AXButton" && AX.label(of: $0) == label }).last
            {
                return AX.press(button)
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    private nonisolated static let sendLabels: Set<String> = ["Envoyer", "Envoyer le message", "Send", "Send message", "Submit"]

    /// Écrit le message dans le champ de la conversation, l'envoie, puis remet ton brouillon.
    private nonisolated static func write(
        _ text: String, in localID: String, keepingDraft: Bool, inAppWith appPID: pid_t
    ) -> Bool {
        guard let field = composer(of: localID, inAppWith: appPID) else { return false }
        let draft = trimmedValue(of: field)
        guard draft.isEmpty || keepingDraft else { return false }
        guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success else { return false }

        var sent = false
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.15)
            guard let page = page(of: localID, inAppWith: appPID) else { break }
            if let button = AX.collect(
                in: page, maxDepth: 60, where: { AX.role($0) == "AXButton" && sendLabels.contains(AX.label(of: $0)) }
            ).last(where: { AX.flag($0, kAXEnabledAttribute) }) {
                sent = AX.press(button)
                break
            }
        }
        // Parti : le champ s'est vidé.
        if sent {
            sent = false
            for _ in 0..<10 where !sent {
                Thread.sleep(forTimeInterval: 0.15)
                sent = composer(of: localID, inAppWith: appPID).map { trimmedValue(of: $0) != text } ?? false
            }
        }
        // Le brouillon revient ; un message qui n'est pas parti ne reste pas dans le champ.
        if !sent || !draft.isEmpty, let field = composer(of: localID, inAppWith: appPID) {
            AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, draft as CFString)
        }
        return sent
    }

    private nonisolated static func composer(of localID: String, inAppWith appPID: pid_t) -> AXUIElement? {
        for _ in 0..<10 {
            if let page = page(of: localID, inAppWith: appPID), let field = AX.first(in: page, where: { AX.role($0) == "AXTextArea" }) {
                return field
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }

    private nonisolated static func trimmedValue(of field: AXUIElement) -> String {
        (AX.string(field, kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
