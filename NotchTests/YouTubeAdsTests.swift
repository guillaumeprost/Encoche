import Testing

@testable import Encoche

/// Pubs YouTube : réponses du script de la page et bouton « Passer » lu par l'Accessibilité.
struct YouTubeAdsTests {
    @Test func pageAnswers() {
        #expect(YouTubeAds.parse("none") == .noAd)
        #expect(YouTubeAds.parse("skip") == .skippable)
        #expect(YouTubeAds.parse("ad") == .ad(secondsLeft: nil))
        // Passable mais dans un onglet caché : pas de bouton.
        #expect(YouTubeAds.parse("hidden") == .ad(secondsLeft: nil))
        #expect(YouTubeAds.parse("ad:5") == .ad(secondsLeft: 5))
        #expect(YouTubeAds.parse("ad:0") == .ad(secondsLeft: nil))
        #expect(YouTubeAds.parse("ad:NaN") == .ad(secondsLeft: nil))
        #expect(YouTubeAds.parse("oops") == .failed)
        #expect(YouTubeAds.parse(nil) == .failed)
    }

    @Test func youTubeHosts() {
        #expect(YouTubeAds.isYouTube("www.youtube.com"))
        #expect(YouTubeAds.isYouTube("youtube.com"))
        #expect(YouTubeAds.isYouTube("m.youtube.com"))
        #expect(!YouTubeAds.isYouTube("notyoutube.com"))
        #expect(!YouTubeAds.isYouTube("www.netflix.com"))
    }

    @Test func skipButtonClasses() {
        #expect(YouTubeAds.isSkipButton(classes: ["ytp-skip-ad-button"]))
        #expect(YouTubeAds.isSkipButton(classes: ["ytp-ad-skip-button-modern", "ytp-button"]))
        // « Ignorer la navigation », bouton de lecture.
        #expect(!YouTubeAds.isSkipButton(classes: ["skip-navigation"]))
        #expect(!YouTubeAds.isSkipButton(classes: ["ytp-play-button", "ytp-button"]))
        #expect(!YouTubeAds.isSkipButton(classes: []))
    }

    @Test func scriptsNeverClickInThePage() {
        // YouTube ignore les clics JavaScript : le script ne fait que regarder.
        #expect(!YouTubeAds.javascript.contains("click"))
        #expect(YouTubeAds.javascript.contains("v.paused"))
        #expect(YouTubeAds.script(for: "com.apple.Safari").contains("do JavaScript"))
        #expect(YouTubeAds.script(for: "com.google.Chrome").contains("execute t javascript"))
        // Ni changement d'app, ni d'onglet, ni de bureau.
        for browser in ["com.apple.Safari", "com.google.Chrome"] {
            let script = YouTubeAds.script(for: browser)
            #expect(!script.contains("activate") && !script.contains("set current tab") && !script.contains("set index"))
        }
    }
}
