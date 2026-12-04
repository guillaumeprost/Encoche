import SwiftUI

/// « Envoyer à Claude Code » : sous-menu des sessions ouvertes, pour un clic droit sur un fichier
/// (Étagère, captures, presse-papier). Rien sans session ouverte.
struct ClaudeSendMenu: View {
    @Environment(ClaudeCodeMonitor.self) private var monitor
    let urls: [URL]

    var body: some View {
        let sessions = monitor.reachableSessions
        if !sessions.isEmpty, !urls.isEmpty {
            Menu {
                ForEach(sessions) { session in
                    Button(session.title.map { "\($0) · \(session.projectName)" } ?? session.projectName) {
                        Task { _ = await monitor.attach(urls, to: session.id) }
                    }
                }
            } label: {
                Label("Envoyer à Claude Code", systemImage: "paperclip")
            }
        }
    }
}

/// Zone de dépôt : des fichiers lâchés ici rejoignent le message en cours de la session.
struct ClaudeDropTarget: ViewModifier {
    @Environment(ClaudeCodeMonitor.self) private var monitor
    /// Session visée (`nil` : pas de dépôt possible ici).
    let session: ClaudeCodeSession?
    @State private var targeted = false

    private var canReceive: Bool { session.map { $0.state != .inactive && $0.pid != nil } ?? false }

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                guard canReceive, let session else { return false }
                Task { @MainActor in
                    let urls = await Self.load(providers)
                    if !urls.isEmpty { _ = await monitor.attach(urls, to: session.id) }
                }
                return true
            }
            .overlay {
                if targeted, canReceive, let session {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.claude, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.claude.opacity(0.14)))
                        .overlay {
                            Label("Envoyer à \(session.title ?? session.projectName)", systemImage: "paperclip")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.claude)
                                .padding(.horizontal, 12)
                        }
                        .allowsHitTesting(false)
                }
            }
    }

    private static func load(_ providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            let url: URL? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
            }
            if let url, url.isFileURL { urls.append(url) }
        }
        return urls
    }
}

extension View {
    /// Les fichiers déposés ici rejoignent le message en cours de la session.
    func claudeDropTarget(_ session: ClaudeCodeSession?) -> some View {
        modifier(ClaudeDropTarget(session: session))
    }
}
