import AppKit
import Observation

/// Pubs YouTube dans le navigateur : repère le bouton « Passer » de YouTube et le clique,
/// sur demande (bouton dans l'encoche) ou tout seul (réglage « Passer les pubs YouTube »).
///
/// On ne bloque rien : on ne fait que le clic que YouTube propose lui-même. Les pubs qui ne
/// se passent pas (bumpers de 6 s…) restent ; on affiche alors le temps qui reste.
///
/// Comme l'image dans l'image : un petit script dans les onglets YouTube (Safari et
/// Chromium, il demande d'autoriser le JavaScript des Apple Events), et pour Safari, à défaut,
/// le bouton de la page trouvé par l'Accessibilité.
@Observable
@MainActor
final class YouTubeAds {
    enum State: Equatable {
        /// Pub en cours, pas encore passable : secondes avant le bouton « Passer », si affichées.
        case playing(secondsLeft: Int?)
        /// YouTube propose « Passer ».
        case skippable
    }

    /// Pub en cours dans l'onglet YouTube, `nil` sans pub.
    private(set) var state: State?
    /// Le navigateur refuse les scripts (nom du navigateur) : l'option est à activer dans ses réglages.
    private(set) var needsJavaScriptPermission: String?
    /// Nombre de pubs passées toutes seules depuis le lancement.
    private(set) var autoSkipped = 0

    @ObservationIgnored var autoSkip: () -> Bool = { false }
    @ObservationIgnored private let music: MusicController
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var skipping = false

    init(music: MusicController) {
        self.music = music
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                try? await Task.sleep(for: self.state == nil ? .seconds(1.5) : .seconds(0.75))
            }
        }
    }

    /// Clic sur « Passer » (bouton de l'encoche).
    func skip() {
        guard let browser = watchedBrowser, !skipping else { return }
        skipping = true
        Task {
            let result = await Self.probe(in: browser, click: true)
            apply(result, browser: browser)
            skipping = false
        }
    }

    // MARK: - Suivi

    /// Navigateur qui joue une vidéo YouTube. Autre site (Netflix, Twitch…) ou site pas encore
    /// connu : rien, ni bouton ni interrogation de la page.
    private var watchedBrowser: String? {
        guard music.isPlayingVideo, let browser = music.externalPlayer,
            let host = music.siteHost, Self.isYouTube(host)
        else { return nil }
        return browser
    }

    nonisolated static func isYouTube(_ host: String) -> Bool {
        host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    private func tick() async {
        // Pub en pause : on garde ce qu'on a, sans réinterroger la page.
        guard let browser = watchedBrowser else {
            state = nil
            return
        }
        guard music.isPlaying, !skipping else { return }
        let result = await Self.probe(in: browser, click: autoSkip())
        apply(result, browser: browser)
    }

    private func apply(_ result: Probe, browser: String) {
        switch result {
        case .noAd:
            state = nil
            needsJavaScriptPermission = nil
        case .ad(let seconds):
            state = .playing(secondsLeft: seconds)
            needsJavaScriptPermission = nil
        case .skippable:
            state = .skippable
        case .skipped:
            state = nil
            autoSkipped += 1
        case .needsJavaScriptPermission:
            state = nil
            needsJavaScriptPermission =
                NSRunningApplication.runningApplications(withBundleIdentifier: browser).first?
                .localizedName ?? "le navigateur"
        case .failed:
            state = nil
        }
    }

    // MARK: - Page

    enum Probe: Equatable {
        case noAd
        case ad(secondsLeft: Int?)
        case skippable
        case skipped
        case needsJavaScriptPermission
        case failed
    }

    /// Réponse du script de la page : « none », « ad », « ad:5 », « skip » ou « skipped ».
    nonisolated static func parse(_ text: String?) -> Probe {
        guard let text else { return .failed }
        switch text {
        case "none": return .noAd
        case "skip": return .skippable
        case "skipped": return .skipped
        case "ad": return .ad(secondsLeft: nil)
        default:
            guard text.hasPrefix("ad:") else { return .failed }
            return .ad(secondsLeft: Int(text.dropFirst(3)).flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// Regarde si une pub passe dans un onglet YouTube du navigateur, et clique « Passer » si
    /// `click` et que YouTube le propose.
    static func probe(in browser: String, click: Bool) async -> Probe {
        let isSafari = browser == PictureInPicture.safari
        guard isSafari || PictureInPicture.chromiumBrowsers.contains(browser) else { return .noAd }
        let (result, error) = await AppleScriptRunner.runReportingError(script(for: browser, click: click), cached: true)
        if let error {
            // « You must enable 'Allow JavaScript from Apple Events'… » : Safari peut encore
            // passer par l'Accessibilité.
            guard error.localizedCaseInsensitiveContains("JavaScript") else { return .failed }
            if isSafari, AXIsProcessTrusted() {
                return await Task.detached { safariSkipButton(click: click) }.value
            }
            return .needsJavaScriptPermission
        }
        return parse(result?.stringValue)
    }

    /// Lancé dans chaque onglet YouTube : le premier qui a une pub **en lecture** répond (une pub
    /// en pause dans un autre onglet n'est pas celle qu'on regarde).
    nonisolated static func javascript(click: Bool) -> String {
        """
        (() => { const p = document.querySelector('#movie_player.ad-showing, .html5-video-player.ad-showing');
          const v = p && p.querySelector('video');
          if (!v || v.paused) return 'none';
          const b = [...p.querySelectorAll('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad button')]
            .find(b => b.offsetParent !== null && !b.disabled && getComputedStyle(b).visibility !== 'hidden');
          if (b) { \(click ? "b.click(); return 'skipped';" : "return 'skip';") }
          const c = p.querySelector('.ytp-preview-ad__text, .ytp-ad-preview-text, .ytp-ad-preview-text-modern, .ytp-preview-ad');
          const n = c && c.offsetParent !== null ? parseInt((c.textContent.match(/\\d+/) || [])[0]) : NaN;
          return n > 0 ? 'ad:' + n : 'ad'; })()
        """
    }

    /// Texte constant par navigateur et par `click` : le script compilé est gardé en cache.
    nonisolated static func script(for browser: String, click: Bool) -> String {
        let code = AppleScriptRunner.escape(javascript(click: click))
        let run =
            browser == PictureInPicture.safari
            ? "do JavaScript \"\(code)\" in t" : "execute t javascript \"\(code)\""
        return """
            tell application id "\(browser)"
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to ""
                        try
                            set u to URL of t
                        end try
                        if u contains "youtube.com/" then
                            set r to \(run)
                            if r is not "none" then return r
                        end if
                    end repeat
                end repeat
            end tell
            return "none"
            """
    }

    // MARK: - Accessibilité (Safari sans JavaScript)

    /// Mots du bouton « Passer » de YouTube, selon sa langue.
    nonisolated static let skipLabels = ["skip", "passer", "ignorer"]

    nonisolated static func isSkipLabel(_ label: String) -> Bool {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Court : pas une vidéo dont le titre contient « passer ».
        return text.count <= 30 && skipLabels.contains { text.hasPrefix($0) }
    }

    /// Cherche le bouton « Passer » dans les pages YouTube de Safari. Sans le script, on ne voit
    /// que ce bouton : pas de compte à rebours.
    private nonisolated static func safariSkipButton(click: Bool) -> Probe {
        guard let safari = NSRunningApplication.runningApplications(withBundleIdentifier: PictureInPicture.safari).first
        else { return .noAd }
        let app = AX.app(safari.processIdentifier)
        for window in AX.elements(app, kAXWindowsAttribute) {
            guard
                let page = AX.first(in: window, maxDepth: 12, where: { AX.role($0) == "AXWebArea" }),
                urlString(of: page)?.contains("youtube.com/") == true
            else { continue }
            // Une page YouTube compte des milliers d'éléments : on s'arrête au bout de 150 ms
            // (le lecteur est en haut de la page, parcouru en premier).
            let deadline = Date().addingTimeInterval(0.15)
            if let found = AX.first(
                in: page, maxDepth: 30,
                where: { element in
                    Date() > deadline || (AX.role(element) == "AXButton" && isSkipLabel(AX.label(of: element)))
                }), AX.role(found) == "AXButton", isSkipLabel(AX.label(of: found))
            {
                guard click else { return .skippable }
                return AX.press(found) ? .skipped : .skippable
            }
        }
        return .noAd
    }

    /// Adresse d'une page web (attribut AXURL : une URL, parfois un texte).
    private nonisolated static func urlString(of page: AXUIElement) -> String? {
        var value: AnyObject?
        AXUIElementCopyAttributeValue(page, kAXURLAttribute as CFString, &value)
        return (value as? URL)?.absoluteString ?? value as? String
    }
}
