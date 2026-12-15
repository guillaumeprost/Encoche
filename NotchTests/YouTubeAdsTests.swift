import Testing

@testable import Encoche

/// Pubs YouTube : réponses du script de la page et bouton « Passer » lu par l'Accessibilité.
struct YouTubeAdsTests {
    @Test func pageAnswers() {
        #expect(YouTubeAds.parse("none") == .noAd)
        #expect(YouTubeAds.parse("skip") == .skippable)
        #expect(YouTubeAds.parse("skipped") == .skipped)
        #expect(YouTubeAds.parse("ad") == .ad(secondsLeft: nil))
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

    @Test func skipButtonLabels() {
        #expect(YouTubeAds.isSkipLabel("Skip"))
        #expect(YouTubeAds.isSkipLabel("Passer"))
        #expect(YouTubeAds.isSkipLabel(" Ignorer "))
        #expect(YouTubeAds.isSkipLabel("Skip Ad"))
        // Pas le titre d'une vidéo qui commence par « Passer ».
        #expect(!YouTubeAds.isSkipLabel("Passer son permis en 2 semaines : mon expérience complète"))
        #expect(!YouTubeAds.isSkipLabel("Lecture"))
    }

    @Test func scriptsOnlyClickWhenAsked() {
        #expect(YouTubeAds.javascript(click: true).contains("b.click()"))
        #expect(!YouTubeAds.javascript(click: false).contains("b.click()"))
        #expect(YouTubeAds.script(for: "com.apple.Safari", click: false).contains("do JavaScript"))
        #expect(YouTubeAds.script(for: "com.google.Chrome", click: false).contains("execute t javascript"))
    }
}
