import Foundation

/// Notifications de l'encoche pour Claude Code : demandes de permission, questions,
/// session qui t'attend et fin de tâche.
@MainActor
enum ClaudeAlerts {
    typealias Decide = @MainActor (PendingPermission.Decision) -> Void
    typealias Focus = @MainActor () -> Void
    /// Un clic sur la notification : l'app où tourne la session, ou à défaut la session dans l'encoche.
    typealias Open = @MainActor () -> Void

    /// Demande de permission : Refuser, Terminal, Toujours (si Claude Code le propose), Autoriser.
    static func permission(
        _ permission: PendingPermission, decide: @escaping Decide, focus: @escaping Focus, open: @escaping Open
    ) -> NotchAlert {
        var alert = NotchAlert(
            icon: .symbol("hand.raised.fill", .claude),
            source: "Claude Code",
            title: String(localized: "\(permission.projectName) demande : \(permission.toolName)"),
            // Ce que « Toujours » autoriserait, pour décider en connaissance de cause.
            body: [permission.summary, permission.alwaysDescription.map { String(localized: "Toujours : \($0)") }].compactMap { $0 }
                .joined(separator: "\n"),
            action: .run(open)
        )
        var buttons: [NotchAlert.Button] = [
            .init(label: String(localized: "Refuser"), role: .destructive) { decide(.deny) },
            .init(label: String(localized: "Terminal"), role: .normal) { decide(.terminal) },
        ]
        if permission.canAllowAlways {
            let always = String(localized: "Toujours", comment: "Button: always allow this permission")
            buttons.append(.init(label: always, role: .normal) { decide(.allowAlways) })
        }
        buttons.append(.init(label: String(localized: "Autoriser"), role: .primary) { decide(.allow) })
        alert.buttons = buttons
        return alert
    }

    /// Plan proposé par Claude (sortie du mode plan) : son début, « Lire » pour l'ouvrir en entier dans
    /// l'encoche, « Affiner » pour qu'il continue, « Valider » pour qu'il commence.
    static func plan(
        _ permission: PendingPermission, decide: @escaping Decide, focus: @escaping Focus, read: @escaping Open
    ) -> NotchAlert {
        var alert = NotchAlert(
            icon: .symbol("list.bullet.clipboard.fill", .claude),
            source: "Claude Code",
            title: String(localized: "Plan prêt · \(permission.projectName)"),
            body: permission.plan.map(ClaudePlanText.preview),
            action: .run(focus)
        )
        alert.buttons = [
            .init(label: String(localized: "Lire", comment: "Button: read the full plan"), role: .normal) { read() },
            .init(label: String(localized: "Affiner", comment: "Button: keep refining the plan"), role: .normal) { decide(.refinePlan) },
            .init(label: String(localized: "Valider", comment: "Button: approve the plan"), role: .primary) {
                decide(.approvePlan(autoEdits: false))
            },
        ]
        return alert
    }

    /// Question de Claude : son texte et un bouton par réponse. Plusieurs questions se suivent dans la
    /// même notification ; à plusieurs réponses, on coche puis on valide.
    static func question(_ permission: PendingPermission, decide: @escaping Decide, focus: @escaping Focus) -> NotchAlert? {
        guard let question = permission.currentQuestion else { return nil }
        let count = permission.questions.count
        var alert = NotchAlert(
            icon: .symbol("questionmark.bubble.fill", .claude),
            source: count > 1 ? "\(permission.questionIndex + 1)/\(count)" : "Claude Code",
            title: String(localized: "\(permission.projectName) te demande"),
            body: question.text,
            action: .run(focus)
        )
        let other = NotchAlert.Button(label: String(localized: "Autre…"), role: .normal) {
            decide(.terminal)
            focus()
        }
        if question.allowsMultiple {
            alert.buttons =
                [other]
                + question.options.map { label in
                    .init(label: permission.selection.contains(label) ? "✓ \(label)" : label, role: .normal) { decide(.toggle(label)) }
                }
            if !permission.selection.isEmpty {
                alert.buttons.append(.init(label: String(localized: "Valider"), role: .primary) { decide(.submitAnswers) })
            }
        } else {
            alert.buttons = [other] + optionButtons(question.options) { decide(.answer($0)) }
        }
        return alert
    }

    /// Session qui attend quelque chose de toi (message de Claude Code).
    static func waiting(project: String, message: String, focus: @escaping Focus) -> NotchAlert {
        NotchAlert(
            icon: .symbol("hand.raised.fill", .claude),
            source: "Claude Code",
            title: String(localized: "\(project) t'attend"),
            body: message.isEmpty ? nil : translated(message),
            action: .run(focus)
        )
    }

    /// Messages courants de Claude Code (en anglais) traduits ; les autres restent tels quels.
    nonisolated static func translated(_ message: String) -> String {
        if let match = message.firstMatch(of: /^Claude needs your permission to use (.+)$/) {
            return String(localized: "Claude a besoin de ton autorisation pour \(String(match.1))")
        }
        switch message {
        case "Claude is waiting for your input": return String(localized: "Claude attend ta réponse")
        case "Claude Code needs your attention": return String(localized: "Claude Code a besoin de toi")
        case "Claude needs your approval for the plan": return String(localized: "Claude attend que tu valides son plan")
        default: return message
        }
    }

    /// Fin de tâche avec le début de la réponse de Claude ; s'il propose des réponses,
    /// sa question et un bouton par réponse (3 au plus).
    static func done(
        _ session: ClaudeCodeSession, reply: String?, choose: @escaping @MainActor (String) -> Void,
        focus: @escaping Focus, open: @escaping Open
    ) -> NotchAlert {
        let name = session.title ?? session.projectName
        guard let choices = session.choices else {
            // Un clic ouvre la réponse en entier dans l'encoche.
            // Le bilan (fichiers, lignes, tests) à droite du titre : le texte reste à la réponse de Claude,
            // qui n'a qu'une ligne tant que la notification n'est pas survolée.
            // Tests en échec : icône orange, à voir avant de passer à autre chose.
            let testsFailed = session.testsPassed == false
            return NotchAlert(
                icon: testsFailed ? .symbol("exclamationmark", .orange) : .symbol("checkmark", .green),
                source: session.changeSummary ?? session.projectName,
                title: String(localized: "Terminé · \(name)"),
                body: reply.map(ClaudeCodeMonitor.plainSummary),
                action: .run(open)
            )
        }
        var alert = NotchAlert(
            icon: .symbol("questionmark.bubble.fill", .claude),
            source: session.projectName,
            // La question en entier : c'est à elle que répondent les boutons.
            title: String(localized: "\(name) te demande"),
            body: choices.question,
            action: .run(open)
        )
        alert.buttons =
            [.init(label: String(localized: "Plus tard"), role: .normal) {}] + optionButtons(Array(choices.options.prefix(3)), choose)
        return alert
    }

    /// Un bouton par réponse proposée, la première mise en avant.
    private static func optionButtons(
        _ labels: [String], _ choose: @escaping @MainActor (String) -> Void
    ) -> [NotchAlert.Button] {
        labels.enumerated().map { index, label in
            .init(label: label, role: index == 0 ? .primary : .normal) { choose(label) }
        }
    }
}
