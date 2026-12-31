import AppKit
import Observation

@Observable
@MainActor
final class NotchViewModel {
    var isOpen = false
    /// Taille de l'encoche physique (ou d'une encoche simulée sur un écran sans encoche).
    var notchSize = CGSize(width: 185, height: 32)
    var hasPhysicalNotch = true
    /// Écran principal de macOS (celui qui porte la barre de menus).
    var isPrimaryScreen = true
    /// Garde l'encoche ouverte même si la souris sort (saisie en cours dans un champ).
    var holdOpen = false
    /// Rangée au-dessus de l'écran (app en plein écran, barre de menus masquée).
    var isRetracted = false
    /// Une notification est affichée (encoche élargie façon Dynamic Island).
    var showsAlert = false
    /// La notification affichée porte des boutons (demande de permission).
    var alertHasButtons = false
    /// Rangées de boutons en plus de la première (réponses longues).
    var alertExtraButtonRows = 0
    /// Notification survolée dont le texte est long : elle se déplie pour l'afficher en entier.
    var alertExpanded = false
    /// Hauteur du champ de réponse (et des réponses rapides) de la notification, 0 s'il est masqué.
    var alertReplyHeight: CGFloat = 0
    /// Lecteur d'un vocal sous la notification.
    var alertMediaHeight: CGFloat = 0
    /// Un indicateur (volume, luminosité, batterie) est affiché sous l'encoche repliée.
    var showsHUD = false
    /// Ligne en direct sous l'encoche repliée : paroles (karaoké) ou ce que fait Claude.
    var showsLiveLine = false
    /// Colonnes de l'accueil, selon les réglages et les apps ouvertes.
    var homeColumns = HomeColumns()
    /// Largeur dont la barre du haut a besoin (onglets, puces, actions), mesurée à l'affichage ;
    /// `nil` tant qu'elle ne s'est jamais affichée sur cet écran.
    var topBarWidth: CGFloat?
    /// Largeur de l'écran : l'encoche ouverte n'en dépasse jamais.
    var screenWidth: CGFloat = .infinity
    /// Élargissement de l'encoche ouverte sur cet écran (plus large sur les écrans sans encoche).
    var openWidthScale: CGFloat = 1
    /// Hauteur de l'Accueil choisie pour cet écran (ordinaire sur celui du Mac).
    var homeHeight = AppSettings.HomeHeight.normal
    var screenHeight: CGFloat = 0
    /// Écran du Mac et son encoche, dont l'Accueil reprend la proportion ; par défaut, un MacBook Pro 14".
    var macScreenHeight: CGFloat = 982
    var macNotchHeight: CGFloat = 32

    /// Hauteur ajoutée à l'Accueil sur cet écran.
    var homeTallHeight: CGFloat {
        switch homeHeight {
        case .normal: return 0
        case .tall: return Self.tallHomeExtraHeight
        case .likeMac:
            let onMac = macNotchHeight + homeBaseHeight
            let wanted = onMac * screenHeight / macScreenHeight
            return min(max((wanted - notchSize.height - homeBaseHeight).rounded(), 0), Self.maxHomeTallHeight)
        }
    }

    /// Hauteur ordinaire de l'Accueil, sous la rangée de l'encoche.
    private var homeBaseHeight: CGFloat {
        Self.expandedContentHeight + Self.homeListExtraHeight + (homeColumns.hasBottomRow ? Self.homeExtraHeight : 0)
    }

    static let tallHomeExtraHeight: CGFloat = 105
    static let maxHomeTallHeight: CGFloat = 200
    /// À partir de là, l'Accueil a la place d'une grande pochette et d'événements agrandis.
    static let largeHomeThreshold: CGFloat = 80

    static let expandedBodyWidth: CGFloat = 640
    /// Largeur en plus de l'encoche physique, avant la première mesure de la barre du haut.
    static let sideSpaceAroundNotch: CGFloat = 520
    /// Marges de la barre du haut dans l'encoche ouverte.
    static let topBarPadding: CGFloat = 18
    /// Espace laissé de chaque côté de l'écran quand l'encoche ouverte est plafonnée.
    static let screenMargin: CGFloat = 24

    /// Largeur du corps de l'encoche ouverte : celle du contenu de l'onglet, élargie pour que la
    /// barre du haut tienne sans chevauchement, et plafonnée à la largeur de l'écran.
    private func openBodyWidth(extraWidth: CGFloat) -> CGFloat {
        let topBar =
            topBarWidth.map { $0 + 2 * Self.topBarPadding }
            ?? (hasPhysicalNotch ? notchSize.width + Self.sideSpaceAroundNotch : 0)
        let wanted = max((Self.expandedBodyWidth + extraWidth) * openWidthScale, topBar)
        return min(
            wanted, Self.maxOpenBodyWidth * openWidthScale, screenWidth - 2 * Self.screenMargin - 2 * topRadius)
    }

    /// Plus large corps ouvert (l'accueil, ou une barre d'onglets bien remplie) : la fenêtre est
    /// taillée pour lui, une encoche plus large serait coupée des deux côtés.
    static var maxOpenBodyWidth: CGFloat { expandedBodyWidth + maxExtraWidth }
    static let expandedContentHeight: CGFloat = 136
    /// Hauteur en plus pour l'accueil, qui porte le champ Claude et les raccourcis favoris sous ses colonnes.
    static let homeExtraHeight: CGFloat = 42
    /// Hauteur en plus pour que trois lignes d'« À suivre » se lisent sans défiler.
    static let homeListExtraHeight: CGFloat = 68
    static let calendarExtraHeight: CGFloat = 96
    static let claudeExtraHeight: CGFloat = 110
    /// Trois rangées de conversations sous les filtres. La plus grande hauteur : la fenêtre est taillée pour elle.
    static let messagesExtraHeight: CGFloat = 132
    /// Largeur en plus, au plus, par rapport au corps ouvert ordinaire.
    static let maxExtraWidth: CGFloat = 351

    /// Marges du contenu de l'onglet dans l'encoche ouverte (de chaque côté : 24).
    static let contentPadding: CGFloat = 48

    /// Largeur ajoutée à l'encoche ouverte selon l'onglet ; pour l'accueil, celle de ses colonnes.
    private func extraWidth(for tab: NotchTab) -> CGFloat {
        guard tab == .home else { return 0 }
        return homeColumns.contentWidth + Self.contentPadding - Self.expandedBodyWidth
    }

    /// Hauteur ajoutée à l'encoche ouverte selon l'onglet.
    private func extraHeight(for tab: NotchTab) -> CGFloat {
        switch tab {
        case .home: return homeBaseHeight - Self.expandedContentHeight + homeTallHeight
        case .messages: return Self.messagesExtraHeight
        case .calendar, .music, .reminders, .clickUp: return Self.calendarExtraHeight
        case .claude: return Self.claudeExtraHeight
        default: return 0
        }
    }
    static let alertBodyWidth: CGFloat = 380
    static let alertContentHeight: CGFloat = 66
    static let alertButtonsHeight: CGFloat = 36
    static let alertExpandedExtraHeight: CGFloat = 46
    static let alertReplyFieldHeight: CGFloat = 37
    static let alertSuggestionsHeight: CGFloat = 30
    static let alertVoiceHeight: CGFloat = 35
    static let hudHeight: CGFloat = 26
    static let liveLineHeight: CGFloat = 26
    /// Plus large que l'activité seule, pour que les phrases tiennent.
    static let liveLineBodyWidth: CGFloat = 400

    var topRadius: CGFloat { isOpen || showsAlert ? 12 : 6 }
    var bottomRadius: CGFloat { isOpen ? 26 : showsAlert ? 22 : showsHUD || showsLiveLine ? 16 : 9 }

    /// Largeur d'une case latérale de la « live activity » repliée.
    var activitySlotWidth: CGFloat { notchSize.height + 8 }
    /// Une activité en direct agrandit un peu l'encoche vers le bas, pour qu'on la remarque.
    static let activityExtraHeight: CGFloat = 7
    var activityHeight: CGFloat { notchSize.height + Self.activityExtraHeight }

    /// Taille totale de la forme, évasements du haut compris.
    func shapeSize(showsActivity: Bool, tab: NotchTab) -> CGSize {
        let extraWidth = extraWidth(for: tab)
        let extraHeight = extraHeight(for: tab)
        let bodyWidth: CGFloat
        let height: CGFloat
        if isOpen {
            // Avec une encoche physique, les onglets se répartissent de chaque côté de la caméra :
            // un peu plus de largeur pour que les boutons de gauche et de droite tiennent à côté.
            bodyWidth = openBodyWidth(extraWidth: extraWidth)
            height = notchSize.height + Self.expandedContentHeight + extraHeight
        } else if showsAlert {
            bodyWidth = max(alertHasButtons ? 440 : Self.alertBodyWidth, notchSize.width + 2 * activitySlotWidth)
            height =
                notchSize.height + Self.alertContentHeight + (alertHasButtons ? Self.alertButtonsHeight : 0)
                + CGFloat(alertExtraButtonRows) * NotchAlert.buttonRowHeight
                + (alertExpanded ? Self.alertExpandedExtraHeight : 0)
                + alertReplyHeight + alertMediaHeight
        } else if showsHUD {
            bodyWidth = notchSize.width + 2 * activitySlotWidth
            height = notchSize.height + Self.hudHeight
        } else if showsLiveLine {
            bodyWidth = max(notchSize.width + 2 * activitySlotWidth, Self.liveLineBodyWidth)
            height = activityHeight + Self.liveLineHeight
        } else if showsActivity {
            bodyWidth = notchSize.width + 2 * activitySlotWidth
            height = activityHeight
        } else {
            bodyWidth = notchSize.width
            height = notchSize.height
        }
        return CGSize(width: bodyWidth + 2 * topRadius, height: height)
    }
}
