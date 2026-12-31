import AppKit
import Observation

/// Pubs YouTube dans le navigateur : repère le bouton « Passer » de YouTube et le clique,
/// sur demande (bouton dans l'encoche) ou tout seul (réglage « Passer les pubs YouTube »).
///
/// On ne bloque rien : on ne fait que le clic que YouTube propose lui-même. Les pubs qui ne
/// se passent pas (bumpers de 6 s…) restent ; on affiche alors le temps qui reste.
///
/// Un petit script dans les onglets YouTube repère la pub (il demande d'autoriser le JavaScript
/// des Apple Events ; Safari s'en passe, par l'Accessibilité). Le clic, lui, passe toujours par
/// l'Accessibilité : YouTube ignore `click()` en JavaScript, qui n'est pas un vrai clic
/// (`isTrusted` faux), alors qu'un appui par l'Accessibilité en est un.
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
    /// Sans l'Accessibilité, on voit la pub mais on ne peut pas cliquer « Passer ».
    private(set) var needsAccessibility = false

    @ObservationIgnored var autoSkip: () -> Bool = { false }
    @ObservationIgnored private let music: MusicController
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Clic en cours : Chrome met un instant à exposer sa page.
    private(set) var isSkipping = false
    /// Essais automatiques ratés sur la pub en cours : au-delà de 3, on laisse le bouton.
    @ObservationIgnored private var failedAutoSkips = 0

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

    /// Clic sur « Passer » (bouton de l'encoche), sans changer de bureau, d'app ni d'onglet.
    func skip() {
        guard let browser = watchedBrowser, !isSkipping else { return }
        isSkipping = true
        Task {
            defer { isSkipping = false }
            _ = await press(in: browser)
            apply(await Self.probe(in: browser), browser: browser)
        }
    }

    /// Appuie sur « Passer », puis laisse à YouTube le temps de réagir.
    private func press(in browser: String) async -> Bool {
        needsAccessibility = !AXIsProcessTrusted()
        guard !needsAccessibility else { return false }
        let pressed = await Task.detached { Self.pressSkipButton(in: browser) }.value
        if pressed { try? await Task.sleep(for: .seconds(0.5)) }
        return pressed
    }

    // MARK: - Suivi

    /// Navigateur à surveiller. Pendant une pub, YouTube annonce à macOS le titre de la pub, pas
    /// celui de l'onglet : le site est alors incertain, et c'est la page qui dit s'il y a une pub.
    /// Vidéo retrouvée sur un autre site (Netflix, Twitch…) : on n'interroge rien.
    private var watchedBrowser: String? {
        guard music.isPlayingVideo, let browser = music.externalPlayer else { return nil }
        if music.siteMatchesTitle, let host = music.siteHost, !Self.isYouTube(host) { return nil }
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
        guard music.isPlaying, !isSkipping else { return }
        apply(await Self.probe(in: browser), browser: browser)
        guard state == .skippable, !isSkipping, autoSkip(), failedAutoSkips < 3 else { return }
        isSkipping = true
        defer { isSkipping = false }
        _ = await press(in: browser)
        apply(await Self.probe(in: browser), browser: browser)
        if state == .skippable { failedAutoSkips += 1 }
    }

    private func apply(_ result: Probe, browser: String) {
        switch result {
        case .noAd, .failed: state = nil
        case .ad(let seconds): state = .playing(secondsLeft: seconds)
        case .skippable: state = .skippable
        case .needsJavaScriptPermission: state = nil
        }
        if state != .skippable { failedAutoSkips = 0 }
        if result == .needsJavaScriptPermission {
            needsJavaScriptPermission =
                NSRunningApplication.runningApplications(withBundleIdentifier: browser).first?
                .localizedName ?? String(localized: "le navigateur")
        } else if result != .failed {
            needsJavaScriptPermission = nil
        }
    }

    // MARK: - Page

    enum Probe: Equatable {
        case noAd
        case ad(secondsLeft: Int?)
        case skippable
        case needsJavaScriptPermission
        case failed
    }

    /// Réponse du script de la page : « none », « ad », « ad:5 », « skip » ou « hidden ».
    nonisolated static func parse(_ text: String?) -> Probe {
        guard let text else { return .failed }
        switch text {
        case "none": return .noAd
        case "skip": return .skippable
        case "ad", "hidden": return .ad(secondsLeft: nil)
        default:
            guard text.hasPrefix("ad:") else { return .failed }
            return .ad(secondsLeft: Int(text.dropFirst(3)).flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// Regarde si une pub passe dans un onglet YouTube du navigateur, sans rien cliquer.
    static func probe(in browser: String) async -> Probe {
        guard PictureInPicture.isSupported(browser) else { return .noAd }
        let (result, error) = await AppleScriptRunner.runReportingError(script(for: browser), cached: true)
        guard let error else { return parse(result?.stringValue) }
        // « You must enable 'Allow JavaScript from Apple Events'… »
        guard error.localizedCaseInsensitiveContains("JavaScript") else { return .failed }
        if browser == PictureInPicture.safari, AXIsProcessTrusted() {
            // Court : appelé en boucle, sur une page de milliers d'éléments.
            let found = await Task.detached { skipButton(in: browser, within: 0.15) != nil }.value
            return found ? .skippable : .noAd
        }
        return .needsJavaScriptPermission
    }

    /// Lancé dans chaque onglet YouTube : le premier qui a une pub **en lecture** répond (une pub
    /// en pause dans un autre onglet n'est pas celle qu'on regarde).
    nonisolated static let javascript = """
        (() => { const p = document.querySelector('.html5-video-player.ad-showing');
          const v = p && p.querySelector('video');
          if (!v || v.paused) return 'none';
          const b = [...p.querySelectorAll('button[class*="skip-ad"], button[class*="ad-skip"]')]
            .find(b => b.offsetParent !== null && !b.disabled && getComputedStyle(b).visibility !== 'hidden');
          if (b) return 'skip';
          const c = p.querySelector('.ytp-preview-ad__text, .ytp-ad-preview-text, .ytp-ad-preview-text-modern, .ytp-preview-ad');
          const n = c && c.offsetParent !== null ? parseInt((c.textContent.match(/\\d+/) || [])[0]) : NaN;
          return n > 0 ? 'ad:' + n : 'ad'; })()
        """

    /// Texte constant par navigateur : le script compilé est gardé en cache.
    /// « hidden » : pub passable, mais dans un onglet caché derrière un autre. On ne peut pas y
    /// cliquer sans l'afficher, ce qui dérangerait : on ne propose pas le bouton.
    nonisolated static func script(for browser: String) -> String {
        let code = AppleScriptRunner.escape(javascript)
        let isSafari = browser == PictureInPicture.safari
        let run = isSafari ? "do JavaScript \"\(code)\" in t" : "execute t javascript \"\(code)\""
        let isHidden =
            isSafari ? "index of t is not index of current tab of w" : "id of t is not id of active tab of w"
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
                            if r is "skip" and \(isHidden) then return "hidden"
                            if r is not "none" then return r
                        end if
                    end repeat
                end repeat
            end tell
            return "none"
            """
    }

    // MARK: - Bouton de la page, par l'Accessibilité

    /// Bouton « Passer » de YouTube, reconnu à sa classe : ne dépend pas de la langue.
    nonisolated static func isSkipButton(classes: [String]) -> Bool {
        classes.contains { $0.contains("skip-ad") || $0.contains("ad-skip") }
    }

    /// Cherche le bouton dans les onglets affichés, `within` secondes au plus.
    /// `allSpaces` : aussi dans les fenêtres des autres bureaux.
    private nonisolated static func skipButton(
        in browser: String, within seconds: Double, allSpaces: Bool = false
    ) -> AXUIElement? {
        let deadline = Date().addingTimeInterval(seconds)
        func matches(_ element: AXUIElement) -> Bool {
            AX.role(element) == "AXButton" && isSkipButton(classes: AX.strings(element, "AXDOMClassList"))
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: browser) {
            let pid = app.processIdentifier
            let windows = allSpaces ? AX.windowsOnAllSpaces(pid) : AX.elements(AX.app(pid), kAXWindowsAttribute)
            for window in windows {
                if let found = AX.first(in: window, where: { Date() > deadline || matches($0) }), matches(found) {
                    return found
                }
            }
        }
        return nil
    }

    /// Chrome et ses dérivés n'exposent leurs pages qu'à la demande, après un instant : on la fait
    /// le temps du clic, puis on remet le réglage comme il était.
    private nonisolated static func pressSkipButton(in browser: String) -> Bool {
        let enhanced = "AXEnhancedUserInterface" as CFString
        var changed: [AXUIElement] = []
        defer { for app in changed { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) } }
        // Chrome met environ 2 s à exposer une page YouTube : on n'insiste pas au-delà de 6 s.
        let deadline = Date().addingTimeInterval(6)
        for attempt in 0..<(browser == PictureInPicture.safari ? 3 : 16) {
            guard Date() < deadline else { return false }
            if let button = skipButton(in: browser, within: 1.5)
                ?? skipButton(in: browser, within: 1.5, allSpaces: true)
            {
                return AX.press(button)
            }
            if attempt == 0, browser != PictureInPicture.safari {
                for running in NSRunningApplication.runningApplications(withBundleIdentifier: browser) {
                    let app = AX.app(running.processIdentifier)
                    guard !AX.flag(app, enhanced as String) else { continue }
                    AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue)
                    changed.append(app)
                }
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }
}
