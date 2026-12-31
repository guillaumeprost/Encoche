import SwiftUI

/// Le petit personnage en pixels de Claude Code, animé selon ce qu'il fait.
///
/// Le motif reprend celui que Claude Code affiche dans le terminal (blocs « ▐▛███▜▌ »).
/// Dans le terminal, un caractère fait deux pixels de large et deux de haut, chacun deux fois
/// plus haut que large : on garde ces proportions.
struct ClaudeMascot: View {
    enum Mood: Equatable {
        /// Au repos : il cligne des yeux et jette de temps en temps un coup d'œil à gauche et à droite.
        case idle
        /// Au travail (commande, agent) : il trottine.
        case working
        /// Il réfléchit (entre deux outils) : les yeux en l'air, il se balance doucement.
        case thinking
        /// Il lit des fichiers ou cherche dans le code : ses yeux balaient de gauche à droite.
        case reading
        /// Il modifie des fichiers : les yeux baissés, il tape vite des deux bras.
        case typing
        /// Il cherche sur le web : il regarde d'un côté, puis de l'autre, en se penchant.
        case searching
        /// Il compacte la conversation : il s'écrase et se détend comme un accordéon.
        case compacting
        /// Il t'attend : il agite les bras.
        case waiting
        /// Tâche terminée : il saute, les deux bras en l'air.
        case celebrating
        /// Une commande ou un outil vient d'échouer : il tremble, les yeux plissés.
        case worried
        /// Session fermée : yeux fermés, il respire lentement.
        case sleeping

        /// Humeur d'une session au travail d'après l'outil en cours.
        static func working(tool: String?, compacting: Bool) -> Mood {
            if compacting { return .compacting }
            guard let tool else { return .thinking }
            switch tool {
            case "Read", "Grep", "Glob", "LS", "NotebookRead": return .reading
            case "Edit", "MultiEdit", "Write", "NotebookEdit": return .typing
            case "WebSearch", "WebFetch": return .searching
            default: return .working
            }
        }
    }

    var mood: Mood = .idle
    var color: Color = .claude

    /// Largeur et hauteur du motif, en pixels.
    static let columns = 18
    static let rows = 5
    /// Un pixel du terminal est deux fois plus haut que large.
    static let aspectRatio = CGFloat(columns) / CGFloat(rows * 2)

    /// Au repos : un cycle de 12 s, avec deux clignements et un coup d'œil de chaque côté.
    nonisolated fileprivate static let idleCycle: TimeInterval = 12
    nonisolated fileprivate static let blinkLength: TimeInterval = 0.15
    /// Débuts des clignements et du coup d'œil dans le cycle (secondes).
    nonisolated fileprivate static let blinks: [TimeInterval] = [0, 4]
    nonisolated fileprivate static let glanceLeft: TimeInterval = 8.2
    nonisolated fileprivate static let glanceRight: TimeInterval = 8.9
    nonisolated fileprivate static let glanceEnd: TimeInterval = 9.6
    private static let step: TimeInterval = 0.12

    var body: some View {
        // Au repos, on ne redessine qu'aux changements d'image (et non en continu).
        TimelineView(schedule) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let tick = Int(time / Self.step)
            Canvas { canvas, size in
                draw(in: &canvas, size: size, tick: tick, idle: Self.idleFrame(at: time))
            }
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .accessibilityLabel("Claude Code")
    }

    /// Image du repos à un instant : yeux fermés, ou regard décalé d'une colonne.
    struct IdleFrame: Equatable {
        var blinking = false
        var gaze = 0
    }

    nonisolated static func idleFrame(at time: TimeInterval) -> IdleFrame {
        let t = time.truncatingRemainder(dividingBy: idleCycle)
        if blinks.contains(where: { t >= $0 && t < $0 + blinkLength }) { return IdleFrame(blinking: true) }
        if t >= glanceLeft, t < glanceRight { return IdleFrame(gaze: -1) }
        if t >= glanceRight, t < glanceEnd { return IdleFrame(gaze: 1) }
        return IdleFrame()
    }

    /// Au repos, seulement aux changements d'image ; endormi, une respiration toutes les 1,2 s ;
    /// en réflexion, plus lentement ; sinon une image toutes les 0,12 s.
    private var schedule: AnyTimelineSchedule {
        switch mood {
        case .idle: AnyTimelineSchedule(IdleSchedule())
        case .sleeping: AnyTimelineSchedule(.periodic(from: .now, by: 1.2))
        case .thinking: AnyTimelineSchedule(.periodic(from: .now, by: Self.step * 3))
        default: AnyTimelineSchedule(.periodic(from: .now, by: Self.step))
        }
    }

    // MARK: - Dessin

    private func draw(in canvas: inout GraphicsContext, size: CGSize, tick: Int, idle: IdleFrame) {
        let pixelWidth = size.width / CGFloat(Self.columns)
        let pixelHeight = size.height / CGFloat(Self.rows)
        // Déplacements du corps : rebond (vertical) et balancement (horizontal).
        var bounce: CGFloat = 0
        var shake: CGFloat = 0
        /// Regard : colonnes de décalage des yeux, et demi-pixel refermé en haut (-1, yeux baissés)
        /// ou en bas (1, yeux levés).
        var gaze = 0
        var lookVertical = 0
        var blinking = false
        switch mood {
        case .idle:
            blinking = idle.blinking
            gaze = idle.gaze
        case .working: bounce = tick % 2 == 0 ? -pixelHeight * 0.35 : 0
        case .thinking:
            // Les yeux en l'air, vers la droite, comme quand on cherche une idée.
            lookVertical = 1
            gaze = 1
            shake = [0, 0.25, 0.4, 0.25, 0, -0.25, -0.4, -0.25][tick % 8] * pixelWidth
        case .reading:
            gaze = [-1, -1, 0, 1, 1, 0][tick % 6]
            lookVertical = -1
            bounce = (tick / 8) % 2 == 0 ? 0 : -pixelHeight * 0.12
        case .typing:
            lookVertical = -1
        case .searching:
            let phase = (tick / 7) % 4
            gaze = [-1, 0, 1, 0][phase]
            shake = CGFloat(gaze) * pixelWidth * 0.35
        case .compacting: break
        case .celebrating: bounce = [0, -0.5, -0.9, -0.5][tick % 4] * pixelHeight
        case .sleeping:
            bounce = (tick / 10) % 2 == 0 ? pixelHeight * 0.15 : 0
            blinking = true
        case .worried: shake = tick % 2 == 0 ? -pixelWidth * 0.3 : pixelWidth * 0.3
        case .waiting: break
        }

        // Compactage : le corps s'écrase vers le sol puis se détend, en s'élargissant un peu.
        if mood == .compacting {
            let squash = [1, 0.9, 0.78, 0.7, 0.78, 0.9][tick % 6]
            canvas.translateBy(x: size.width / 2, y: size.height)
            canvas.scaleBy(x: 1 + (1 - squash) * 0.35, y: squash)
            canvas.translateBy(x: -size.width / 2, y: -size.height)
        }

        // Tous les pixels forment un seul tracé, rempli d'un coup : pas de fines lignes entre eux.
        var shape = Path()
        func fill(_ x: Int, _ y: Int, dy: CGFloat = 0, height: CGFloat = 1) {
            shape.addRect(
                CGRect(
                    x: CGFloat(x) * pixelWidth + shake,
                    y: CGFloat(y) * pixelHeight + dy,
                    width: pixelWidth,
                    height: pixelHeight * height
                ))
        }

        // Corps : deux lignes pleines ; les yeux sont des trous, refermés quand il cligne.
        let eyes = [5 + gaze, 12 + gaze]
        for x in 3...14 { fill(x, 0, dy: bounce) }
        for x in 3...14 where blinking || !eyes.contains(x) { fill(x, 1, dy: bounce) }
        // Regard vers le haut ou le bas : la moitié opposée de l'œil se referme.
        if !blinking, lookVertical != 0 {
            for x in eyes {
                fill(x, 1, dy: bounce + (lookVertical > 0 ? pixelHeight * 0.5 : 0), height: 0.5)
            }
        }
        // Inquiet : les yeux se plissent (un demi-pixel refermé).
        if mood == .worried {
            for x in eyes { fill(x, 1, dy: bounce - pixelHeight * 0.5) }
        }

        // Bras : en attente, ils se lèvent l'un après l'autre ; content, les deux à la fois ;
        // en tapant, ils frappent à tour de rôle, vite et de peu.
        let leftUp = (mood == .waiting && tick % 4 < 2) || (mood == .celebrating && tick % 4 != 0)
        let rightUp = (mood == .waiting && tick % 4 >= 2) || (mood == .celebrating && tick % 4 != 0)
        let leftTap: CGFloat = mood == .typing && tick % 2 == 0 ? -pixelHeight * 0.45 : 0
        let rightTap: CGFloat = mood == .typing && tick % 2 == 1 ? -pixelHeight * 0.45 : 0
        // En cherchant, le bras du côté où il regarde se lève en visière.
        let shadeLeft = mood == .searching && gaze < 0
        let shadeRight = mood == .searching && gaze > 0
        for x in 3...14 { fill(x, 2, dy: bounce) }
        fill(1, leftUp || shadeLeft ? 1 : 2, dy: bounce + leftTap)
        fill(2, 2, dy: bounce)
        fill(15, 2, dy: bounce)
        fill(16, rightUp || shadeRight ? 1 : 2, dy: bounce + rightTap)
        for x in 3...14 { fill(x, 3, dy: bounce) }

        // Pattes : au travail, une paire sur deux se lève à chaque pas.
        let legs = [4, 6, 11, 13]
        for (index, x) in legs.enumerated() {
            let lifted = mood == .working && (index % 2 == tick % 2)
            // En sautant, les pattes suivent le corps.
            let jump = mood == .celebrating ? bounce : 0
            fill(x, 4, dy: lifted ? -pixelHeight * 0.45 : jump)
        }
        canvas.fill(shape, with: .color(color))
    }
}

#Preview {
    VStack(spacing: 20) {
        ClaudeMascot(mood: .idle).frame(width: 90)
        ClaudeMascot(mood: .working).frame(width: 90)
        ClaudeMascot(mood: .thinking).frame(width: 90)
        ClaudeMascot(mood: .reading).frame(width: 90)
        ClaudeMascot(mood: .typing).frame(width: 90)
        ClaudeMascot(mood: .searching).frame(width: 90)
        ClaudeMascot(mood: .compacting).frame(width: 90)
        ClaudeMascot(mood: .waiting).frame(width: 90)
        ClaudeMascot(mood: .celebrating).frame(width: 90)
        ClaudeMascot(mood: .worried).frame(width: 90)
        ClaudeMascot(mood: .sleeping).frame(width: 90)
    }
    .padding(30)
    .background(.black)
}

/// Moments où le personnage au repos change d'image : début et fin de chaque clignement,
/// et les trois temps du coup d'œil.
private struct IdleSchedule: TimelineSchedule {
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        let period = ClaudeMascot.idleCycle
        let length = ClaudeMascot.blinkLength
        let offsets =
            (ClaudeMascot.blinks.flatMap { [$0, $0 + length] }
            + [ClaudeMascot.glanceLeft, ClaudeMascot.glanceRight, ClaudeMascot.glanceEnd]).sorted()
        let start = startDate.timeIntervalSinceReferenceDate
        var cycle = (start / period).rounded(.down)
        var index = 0
        return AnyIterator {
            defer {
                index += 1
                if index == offsets.count {
                    index = 0
                    cycle += 1
                }
            }
            return Date(timeIntervalSinceReferenceDate: cycle * period + offsets[index])
        }
    }
}

/// Planning de TimelineView choisi à l'exécution.
private struct AnyTimelineSchedule: TimelineSchedule {
    private let makeEntries: (Date, TimelineScheduleMode) -> AnyIterator<Date>

    init<S: TimelineSchedule>(_ schedule: S) {
        makeEntries = { start, mode in
            var iterator = schedule.entries(from: start, mode: mode).makeIterator()
            return AnyIterator { iterator.next() }
        }
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        makeEntries(startDate, mode)
    }
}
