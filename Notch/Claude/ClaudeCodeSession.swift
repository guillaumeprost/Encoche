import Foundation
import Observation

struct ClaudeCodeSession: Identifiable, Equatable {
    enum State: Equatable {
        case idle
        case working
        /// En attente de toi (permission à accorder, question posée…).
        case waiting
        case done
        /// Session fermée, ou retrouvée dans l'historique au lancement.
        case inactive
    }

    let id: String
    var cwd: String
    var state: State
    var detail: String?
    var updatedAt: Date
    /// Début de la demande en cours (pour afficher depuis combien de temps Claude travaille).
    var workStartedAt: Date?
    /// Dernière demande reçue par Claude Code (gardée une fois la réponse finie).
    var promptedAt: Date?
    /// Processus Claude Code (envoyé par les hooks) : sert à retrouver son app.
    var pid: pid_t?
    /// Titre donné à la session par Claude Code (lu dans la transcription).
    var title: String?
    /// Dernière demande envoyée à Claude.
    var prompt: String?
    /// Plan de la tâche en cours (liste de tâches de Claude).
    var plan: [PlanItem] = []
    /// Agents lancés pendant la demande en cours.
    var agents: [SubAgent] = []
    /// Pourquoi la dernière réponse s'est arrêtée avant la fin (`nil` : normalement).
    var failure: Failure?

    /// Arrêt sur une erreur de l'API, lu dans la conversation.
    struct Failure: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case limit, error }
        /// Identifiant du message d'erreur : une même erreur n'est traitée qu'une fois.
        let id: String
        let kind: Kind
        /// Fin de la limite, quand Claude Code l'indique.
        var resetsAt: Date?
    }

    /// Outil en cours (entre PreToolUse et PostToolUse) : change l'animation du personnage.
    var currentTool: String?

    /// Dernières actions de la demande en cours (« Lit AppSettings.swift »…), la plus récente en dernier.
    var activity: [String] = []

    static let activityLimit = 5

    /// Ajoute une action au fil, sans répéter la précédente.
    mutating func logActivity(_ text: String?) {
        guard let text, !text.isEmpty, activity.last != text else { return }
        activity.append(text)
        if activity.count > Self.activityLimit { activity.removeFirst(activity.count - Self.activityLimit) }
    }
    /// Dernière réponse de Claude.
    var lastMessage: String?
    /// Réponses proposées par Claude à la fin de sa réponse (boutons de l'app Claude).
    var choices: Choices?

    struct Choices: Equatable {
        let question: String
        let options: [String]
    }
    var transcriptPath: String?

    /// Taille de la conversation (tokens) à la dernière réponse, modèle utilisé et fenêtre de contexte.
    var contextTokens: Int?
    var model: String?
    var contextWindow: Int?

    /// Fenêtre de contexte : 1 M pour un modèle « [1m] », un modèle déjà vu au-delà de 200 k (la
    /// transcription ne donne pas sa fenêtre), ou une conversation qui les dépasse ; 200 k sinon.
    static func contextWindow(model: String?, tokens: Int, largeModels: Set<String> = []) -> Int {
        let large = model.map { $0.contains("[1m]") || largeModels.contains($0) } ?? false
        return large || tokens > 200_000 ? 1_000_000 : 200_000
    }

    /// Part du contexte utilisée, entre 0 et 1 (`nil` tant qu'aucune réponse n'a été lue).
    var contextFraction: Double? {
        guard let contextTokens else { return nil }
        let window = contextWindow ?? Self.contextWindow(model: model, tokens: contextTokens)
        return min(Double(contextTokens) / Double(window), 1)
    }

    /// Fichiers modifiés pendant la demande en cours (chemins complets, dans l'ordre).
    var editedFiles: [String] = []
    var linesAdded = 0
    var linesRemoved = 0
    /// Résultat des derniers tests lancés pendant la demande (`nil` : pas de tests).
    var testsPassed: Bool?

    /// Bilan de la demande : « 3 fichiers · +120 −40 · tests ✓ », ou `nil` sans changement.
    var changeSummary: String? {
        var parts: [String] = []
        if !editedFiles.isEmpty {
            let count = editedFiles.count
            parts.append(count == 1 ? String(localized: "1 fichier") : String(localized: "\(count) fichiers"))
            // Court : il tient à droite du titre de la notification.
            if linesAdded + linesRemoved > 0 {
                parts.append(linesRemoved > 0 ? "+\(linesAdded) −\(linesRemoved)" : "+\(linesAdded)")
            }
        }
        if let testsPassed { parts.append(testsPassed ? String(localized: "tests ✓") : String(localized: "tests ✗")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Remet à zéro le bilan au début d'une demande.
    mutating func resetChanges() {
        editedFiles = []
        linesAdded = 0
        linesRemoved = 0
        testsPassed = nil
    }

    struct PlanItem: Equatable, Identifiable {
        enum Status: Equatable { case pending, inProgress, completed }
        let id: Int
        var content: String
        var status: Status
    }

    struct SubAgent: Equatable, Identifiable {
        let id: String
        var name: String
        var isRunning: Bool
    }

    /// « 45 s », « 3 min », « 1 h 05 » : durée de la demande en cours.
    static func elapsed(since start: Date, now: Date = Date()) -> String {
        let seconds = max(Int(now.timeIntervalSince(start)), 0)
        switch seconds {
        case ..<60: return String(localized: "\(seconds) s", comment: "Durée en secondes")
        case ..<3600: return String(localized: "\(seconds / 60) min", comment: "Durée en minutes")
        default:
            return String(
                format: String(localized: "%d h %02d", comment: "Durée : heures et minutes"), seconds / 3600, (seconds % 3600) / 60)
        }
    }

    var planProgress: (done: Int, total: Int) {
        (plan.filter { $0.status == .completed }.count, plan.count)
    }

    var projectName: String { Self.projectName(for: cwd) }

    /// Nom du projet : le dossier de travail de la session.
    static func projectName(for cwd: String) -> String {
        // Un chemin vide désignerait le dossier courant de l'app.
        guard !cwd.isEmpty else { return "Claude Code" }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return name.isEmpty ? "Claude Code" : name
    }

    /// Avancement du plan entre 0 et 1, ou `nil` sans plan.
    var planFraction: Double? {
        let progress = planProgress
        return progress.total > 0 ? Double(progress.done) / Double(progress.total) : nil
    }
}

/// Demande de permission de Claude Code en attente de ta décision dans l'encoche.
@Observable
@MainActor
final class PendingPermission: Identifiable {
    enum Decision: Equatable {
        case allow
        /// Réponse choisie à une question de Claude (outil « AskUserQuestion »).
        case answer(String)
        /// Coche ou décoche une réponse d'une question à plusieurs réponses.
        case toggle(String)
        /// Valide les réponses cochées.
        case submitAnswers
        /// Autoriser et ajouter la règle suggérée par Claude Code (plus de question la prochaine fois).
        case allowAlways
        case deny
        /// Ne rien décider ici : Claude Code poursuit avec sa demande habituelle dans le terminal.
        case terminal
        /// Plan validé (sortie du mode plan) ; `autoEdits` : les modifications de fichiers ne
        /// demanderont plus d'autorisation pendant la session.
        case approvePlan(autoEdits: Bool)
        /// Plan refusé : Claude reste en mode plan et continue de l'affiner.
        case refinePlan
    }

    let id = UUID()
    let sessionID: String
    let projectName: String
    let toolName: String
    let summary: String
    /// Mises à jour de permissions suggérées par Claude Code (« toujours autoriser »).
    let suggestions: [[String: Any]]
    /// Paramètres de l'outil (pour y ajouter la réponse d'une question).
    let input: [String: Any]
    let reply: HookReply
    @ObservationIgnored var alertID: UUID?
    /// Questions de Claude, posées l'une après l'autre ; vide pour les autres demandes.
    let questions: [ClaudeCodeMonitor.Question]
    /// Réponses déjà données, par question.
    private(set) var answers: [String: String] = [:]
    /// Rang de la question affichée.
    private(set) var questionIndex = 0
    /// Réponses cochées de la question affichée.
    private(set) var selection: [String] = []
    /// Pour vérifier dans la conversation si la demande a été tranchée ailleurs (app Claude, terminal).
    @ObservationIgnored var toolUseID: String?

    init(
        sessionID: String, projectName: String, toolName: String, summary: String,
        suggestions: [[String: Any]], input: [String: Any] = [:], reply: HookReply
    ) {
        self.input = input
        self.questions = toolName == "AskUserQuestion" ? ClaudeCodeMonitor.questions(in: input) : []
        self.sessionID = sessionID
        self.projectName = projectName
        self.toolName = toolName
        self.summary = summary
        self.suggestions = suggestions
        self.reply = reply
    }

    /// Question à laquelle répondre maintenant.
    var currentQuestion: ClaudeCodeMonitor.Question? {
        questions.indices.contains(questionIndex) ? questions[questionIndex] : nil
    }

    /// Retient la réponse à la question affichée et passe à la suivante.
    func recordAnswer(_ answer: String) {
        guard let question = currentQuestion else { return }
        answers[question.text] = answer
        questionIndex += 1
        selection = []
    }

    func toggleSelection(_ label: String) {
        if let index = selection.firstIndex(of: label) { selection.remove(at: index) } else { selection.append(label) }
    }

    /// Réponses cochées, dans l'ordre des choix, comme les écrit Claude Code (« A, B »).
    var selectionText: String {
        (currentQuestion?.options ?? []).filter(selection.contains).joined(separator: ", ")
    }

    /// Règles ajoutées par « Toujours » : celles suggérées par Claude Code, sinon une règle
    /// déduite de la demande (préfixe de la commande, domaine…), pour ce projet.
    var alwaysRules: [[String: Any]] {
        if !suggestions.isEmpty { return suggestions }
        return ClaudePermissionRules.rule(tool: toolName, input: input).map { [ClaudePermissionRules.update(for: $0)] } ?? []
    }

    var canAllowAlways: Bool { !isPlan && !alwaysRules.isEmpty }

    /// Claude Code propose son plan et attend ton feu vert pour sortir du mode plan.
    var isPlan: Bool { toolName == "ExitPlanMode" }
    /// Le plan proposé (Markdown).
    var plan: String? { (input["plan"] as? String).flatMap { $0.isEmpty ? nil : $0 } }

    /// Ce que « Toujours » autorisera, lisible (« Bash(npm test:*) »).
    var alwaysDescription: String? { ClaudePermissionRules.describe(alwaysRules) }
    /// Aperçu de la modification demandée (fichiers modifiés ou écrits).
    var diff: [ClaudeActivity.DiffLine]? { ClaudeActivity.diff(tool: toolName, input: input) }
}
