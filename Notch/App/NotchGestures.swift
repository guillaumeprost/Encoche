import AppKit

/// Gestes au trackpad sur l'encoche : glisser à deux doigts vers la gauche ou la droite change
/// de morceau, vers le haut ou le bas règle le volume. Repliée, toute l'encoche y répond ;
/// ouverte, seulement sa bande du haut (le reste défile normalement).
///
/// Logique pure, sans fenêtre : `NotchWindowController` lui passe les défilements.
struct NotchGestures {
    enum Action: Equatable { case nextTrack, previousTrack, volumeUp, volumeDown }

    /// Déplacement horizontal pour changer de morceau (une fois par geste).
    static let swipeDistance: CGFloat = 70
    /// Déplacement vertical pour un cran de volume.
    static let volumeStep: CGFloat = 14

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    /// Sens choisi au début du geste : on ne mélange pas morceau et volume.
    private var axis: Axis?
    private var trackChanged = false

    private enum Axis { case horizontal, vertical }

    /// `began` : premier événement du geste ; `inverted` : défilement naturel de macOS (on veut
    /// le sens des doigts, pas celui du contenu). Les déplacements suivent les doigts.
    mutating func scroll(dx: CGFloat, dy: CGFloat, began: Bool, inverted: Bool) -> [Action] {
        if began { self = NotchGestures() }
        // Sens des doigts : vers le haut et vers la droite positifs.
        let fingerX = inverted ? dx : -dx
        let fingerY = inverted ? -dy : dy
        x += fingerX
        y += fingerY
        if axis == nil, max(abs(x), abs(y)) > 6 {
            axis = abs(x) > abs(y) * 1.5 ? .horizontal : .vertical
        }
        switch axis {
        case .horizontal:
            guard !trackChanged, abs(x) >= Self.swipeDistance else { return [] }
            trackChanged = true
            // Doigts vers la gauche : morceau suivant (comme on tourne une page).
            return [x < 0 ? .nextTrack : .previousTrack]
        case .vertical:
            var actions: [Action] = []
            while abs(y) >= Self.volumeStep {
                actions.append(y > 0 ? .volumeUp : .volumeDown)
                y -= y > 0 ? Self.volumeStep : -Self.volumeStep
            }
            return actions
        case nil:
            return []
        }
    }
}
