import CoreGraphics
import Testing

@testable import Encoche

/// Gestes au trackpad sur l'encoche.
struct NotchGesturesTests {
    /// Un geste en plusieurs événements, défilement naturel (le réglage par défaut de macOS).
    private func gesture(_ steps: [(CGFloat, CGFloat)], inverted: Bool = true) -> [NotchGestures.Action] {
        var gestures = NotchGestures()
        return steps.enumerated().flatMap { index, step in
            gestures.scroll(dx: step.0, dy: step.1, began: index == 0, inverted: inverted)
        }
    }

    @Test func horizontalSwipeChangesTrackOnce() {
        // Doigts vers la gauche (défilement naturel : dx négatif).
        #expect(gesture(Array(repeating: (-20, 1), count: 10)) == [.nextTrack])
        #expect(gesture(Array(repeating: (20, 0), count: 10)) == [.previousTrack])
        // Trop court : rien.
        #expect(gesture([(-20, 0), (-20, 0)]).isEmpty)
    }

    @Test func verticalSwipeStepsTheVolume() {
        // Doigts vers le haut, défilement naturel : dy négatif.
        #expect(gesture([(0, -15), (0, -15)]) == [.volumeUp, .volumeUp])
        #expect(gesture([(0, 30)]) == [.volumeDown, .volumeDown])
        // Sans défilement naturel, le sens des doigts est l'inverse.
        #expect(gesture([(0, 30)], inverted: false) == [.volumeUp, .volumeUp])
    }

    @Test func axisIsChosenAtTheStart() {
        // Commence à la verticale : la suite horizontale ne change pas de morceau.
        let actions = gesture([(0, -15)] + Array(repeating: (-30, 0), count: 5))
        #expect(!actions.contains(.nextTrack))
    }
}
