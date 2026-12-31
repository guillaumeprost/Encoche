<p align="center">
  <img src="docs/icon.png" width="128" alt="Icône d'Encoche">
</p>

<h1 align="center">Encoche</h1>

<p align="center">
  L'encoche du MacBook devient une petite Dynamic Island :<br>
  musique, agenda, notifications, Claude et activités en direct, à portée de souris.
</p>

🇬🇧 [English version](README.en.md) · 📖 [Wiki : le guide complet](https://github.com/guillaumeprost/Encoche/wiki)

<p align="center">
  <img src="docs/screenshots/fr/home.jpg" alt="L'encoche ouverte sur l'Accueil : musique, agenda, pile À suivre et champ Claude">
</p>

---

Encoche vit dans l'encoche de l'écran. Noire en haut pour se fondre avec celle du Mac, elle s'ouvre au survol en verre fumé. Sur un écran sans encoche (écran externe), elle en simule une.

## Fonctionnalités

### Dans l'encoche ouverte

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/fr/messages.jpg" alt="Onglet Messages : les dernières conversations"></td>
    <td width="50%"><img src="docs/screenshots/fr/claude.jpg" alt="Onglet Claude : une session Claude Code en cours"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/fr/music.jpg" alt="Onglet Musique : le lecteur et les paroles synchronisées"></td>
    <td width="50%"><img src="docs/screenshots/fr/clickup.jpg" alt="Onglet ClickUp : les tâches du jour"></td>
  </tr>
</table>

- **Accueil** : le morceau en cours avec ses commandes, l'agenda du jour, la pile **À suivre** et un champ pour poser une question à Claude. L'ordre des colonnes se règle, et jusqu'à 4 raccourcis favoris s'affichent en bas. « À suivre » réunit ce qui demande ton attention : messages (iMessage, WhatsApp, Messenger), mails, réunion qui commence, Claude qui attend, PR, problèmes Sentry, rappels et tâches ClickUp. L'onglet **Messages**, aussi présent à côté d'« À suivre », montre les dernières conversations d'iMessage, de WhatsApp, de Messenger et d'Instagram, avec photos et réponse rapide (Messenger et Instagram : lus par une app compagnon personnelle, sans réponse ; sans elle, seulement les messages Messenger notifiés). Un élément peut être remis à **plus tard** (1 heure ou demain matin), et une PR ou un problème Sentry confié à **Claude Code**.
- **Calendrier** : le mois à gauche, l'agenda du jour choisi à droite, avec les boutons pour rejoindre les visios.
- **Rappels** : les rappels du jour et ceux en retard, à cocher directement dans l'encoche.
- **Musique** : le lecteur (Musique, Spotify, et aussi YouTube dans le navigateur, Deezer, Podcasts…), et au choix les **paroles synchronisées** (la ligne chantée est mise en avant, un clic y saute) ou la **file d'attente** de Musique. Les albums qui en ont une affichent leur **pochette animée** d'Apple Music. Le bouton micro active le **mode karaoké** : la ligne chantée s'affiche sous l'encoche fermée.
- **Raccourcis** : une tuile par raccourci du dossier « Encoche » de l'app Raccourcis (allumer une lampe, lancer une scène…).
- **Étagère** : les fichiers que tu déposes sur l'encoche, ceux reçus par AirDrop et tes dernières captures d'écran, à glisser où tu veux ou à envoyer par AirDrop. Clic droit pour les faire décrire ou résumer par Claude.
- **Presse-papier** : l'historique de ce que tu as copié (textes, images, fichiers), avec des éléments à épingler. Les mots de passe des gestionnaires sont ignorés. Clic droit pour **demander à Claude** : expliquer, traduire, corriger un texte, comprendre une erreur, décrire une image ou résumer un fichier.
- **ClickUp** (quand l'app ClickUp est ouverte, ou tout le temps au choix) : tes tâches en retard, du jour et en cours, à terminer d'un clic. Le champ de création comprend la date, l'heure, la priorité et la liste : « Relire la PR demain 14h !urgent #Mobile » (aussi « vendredi », « 24/12 », « dans 2 semaines », « sans date »). Clic droit sur une tâche pour **changer son statut**, la **reporter** (à une date et une heure précises au besoin), lancer un **Pomodoro chronométré dans ClickUp** (le chrono suit la pause et la fin du minuteur) ou un simple chrono, et la confier à **Claude** : la résumer, la **découper en sous-tâches** à cocher avant de les créer, ou **démarrer une session Claude Code** dessus dans un de tes projets. La section **Activité** montre le dernier commentaire de chaque tâche et signale quand on te mentionne. La section **Chat** liste tes canaux et messages privés, avec leurs derniers messages et un champ pour répondre. Une alerte prévient quelques minutes avant l'échéance d'une tâche, et une erreur de ClickUp s'affiche en haut de l'onglet au lieu de passer inaperçue. Le jeton d'API se règle dans les réglages et reste dans le trousseau.
- **Notifications** : l'historique des notifications, conservé d'un redémarrage à l'autre, et un bouton pour le **résumer avec Claude**.
- **Claude** : ta consommation de tokens du jour et de la semaine (détaillée par projet et par modèle au survol ; un clic affiche les quotas et l'**historique des 30 derniers jours**, jour par jour et par projet), tes 5 dernières sessions Claude Code, avec leur progression, leurs agents, leur conversation et depuis combien de temps elles travaillent, le remplissage du contexte et les tokens consommés par chaque session, un champ pour **répondre à une session** (glisse un fichier sur la session pour le joindre à ton message, ou clic droit sur l'Étagère et le presse-papier → « Envoyer à Claude Code »), **démarrer une session Claude Code** dans un de tes projets (nouvel onglet de Terminal, d'iTerm, de Ghostty ou de Warp) ou poser une question rapide. Pendant qu'une session travaille, l'horloge du champ met ta demande **en file d'attente** : elle part quand Claude a fini, sauf s'il te pose une question. La lune **endort le Mac** une fois tout terminé. À la fin d'une tâche, la notification fait le bilan (fichiers modifiés, lignes, tests). Une demande de modification de fichier montre les lignes changées avant que tu l'autorises, et l'encoche te prévient quand ton quota de 5 heures ou de la semaine dépasse 80 % puis 95 %.

Chaque onglet, sauf l'Accueil, se **désactive** dans **Réglages → Onglets**. Un onglet désactivé quitte la barre, mais s'ouvre encore si une action y mène (fichier déposé, clic sur une notification de Claude).

Quand une musique est chargée, une mini-pochette avec lecture/pause et suivant s'affiche en haut à droite, à côté du bouton **minuteur** (Pomodoro, pause, 1 à 60 minutes). **Glisse un fichier sur l'encoche** pour le poser sur l'Étagère.

### Autour de l'encoche fermée

<p align="center">
  <img src="docs/screenshots/fr/closed.jpg" alt="Activités en direct autour de l'encoche fermée">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/fr/permission.jpg" alt="Une demande d'autorisation de Claude Code, à accepter ou refuser dans l'encoche"></td>
    <td width="50%"><img src="docs/screenshots/fr/message.jpg" alt="Un message WhatsApp avec un champ de réponse et des réponses toutes faites"></td>
  </tr>
</table>

- **Activités en direct** : musique, Claude Code qui travaille (le petit personnage de Claude Code trottine sur une commande, lève les yeux quand il réfléchit, balaie les lignes quand il lit, tape des deux bras quand il écrit, met la main en visière quand il cherche sur le web et s'écrase quand il compacte), minuteur et Pomodoro, réunion dans moins de 10 minutes, mode Concentration, téléchargements, caméra et micro. L'encoche s'agrandit un peu, et une deuxième activité s'affiche dans une **bulle** à côté, comme sur iPhone.
- **Notifications façon iPhone** : toutes les notifications du Mac s'affichent dans l'encoche à la place des bannières de macOS, sur l'écran principal. Au survol, elles se déplient et proposent de les fermer ; un clic ouvre l'app et ferme la notification. Quand ton écran est **partagé ou enregistré** (visio, capture vidéo), elles n'affichent que le nom de l'app : ni expéditeur, ni message, ni photo.
- **WhatsApp et Messages** : la photo de l'expéditeur, un aperçu des photos et vidéos, un lecteur pour les **vocaux** et leur transcription, faite sur le Mac. Au survol, réponds ou envoie une réponse toute faite.
- **Activités de tes scripts** : n'importe quel programme peut afficher une activité dans l'encoche (build, tests, déploiement…) avec le script [`scripts/encoche`](scripts/encoche) ou un simple `curl` (voir plus bas).
- **Claude Code** : quand Claude demande une autorisation ou pose une question, tu **réponds depuis l'encoche**. Quand il sort du mode plan, l'encoche montre son **plan** : **Lire**, **Affiner** (il continue de planifier) ou **Valider** (dans l'onglet Claude, aussi « Valider, éditions auto »). Il te prévient quand le **contexte** d'une session dépasse 85 %, avec un bouton pour la compacter. **Toujours** autorise une règle pour le projet (préfixe de commande, domaine, outil), affichée avant le clic et jamais proposée pour `rm`, `sudo`, `kill` ou une commande qui en lance une autre (`env`, `bash -c`, `xargs`…). Un bouton **+N** passe aux demandes qui attendent derrière, un clic sur la notification ouvre la session dans l'encoche, et le bouton **stop** (deux clics) l'interrompt comme Échap. Ses réponses proposées en fin de tâche deviennent des boutons. Pas de notification quand tu es déjà dans l'app de la session (app Claude, terminal).
- **Pull requests** : l'encoche suit la PR de la branche de chaque session (avec la commande `gh`) et prévient quand elle s'ouvre, quand la **CI passe ou échoue**, quand quelqu'un la **commente** et quand elle est **fusionnée**. Sur un échec ou un commentaire, **Faire corriger par Claude** renvoie le travail à la session. La pastille de la PR (✓, ✗ ou en cours) s'affiche à côté de la session.
- **Claude sans toi** : une session arrêtée par la limite d'utilisation **reprend** quand elle est levée (si c'est dans moins de 6 heures). L'encoche prévient quand **deux sessions modifient le même fichier**, et affiche le soir le **journal** du travail de Claude par projet. Avec un sujet ntfy protégé par un jeton, tu peux **répondre aux autorisations depuis le téléphone** : autoriser les lectures et modifications du projet (si elles tiennent en entier dans la notification), les tests et la compilation, refuser le reste. Les boutons ne contiennent jamais ce jeton : soit un second jeton, limité à l'écriture sur le sujet « -reponse », soit aucun si ce sujet est ouvert à tous en écriture seule.
- **Briefing du matin** : à la première ouverture du Mac avant midi, Claude résume ta journée (agenda, tâches ClickUp, rappels). Désactivable dans les réglages.
- **Invitations** : une invitation reçue dans Calendrier s'affiche avec **Refuser**, **Peut-être** et **Accepter**. Sans réponse, elle quitte l'encoche après quelques secondes mais garde ses boutons dans l'onglet Notifications.
- **Réunions** : un rappel une minute avant, avec un bouton **Préparer** (Claude résume l'invitation et propose des questions) et un bouton **Rejoindre** pour Meet, Zoom, Teams, Webex, FaceTime ou Whereby. Pendant l'appel, l'encoche ouverte propose de **couper le micro**, de **couper la caméra** (Meet, Zoom, Teams) et de **quitter l'appel**. **⌃⌥M** coupe le micro de partout (maintenu, il te laisse parler le temps de l'appui), un vu-mètre montre que tu es bien entendu, et le **mode visio** met la musique en pause et range les notifications sans les afficher.
- **Volume, luminosité, batterie** : affichés sous l'encoche, sans masquer l'activité en cours.
- **Gestes au trackpad** : sur l'encoche, deux doigts vers la gauche ou la droite changent de morceau, vers le haut ou le bas règlent le volume (la molette d'une souris aussi).
- **Appareils Bluetooth** : AirPods, casque ou clavier qui se connectent, avec leur batterie, et une alerte quand celle des AirPods ou du casque est faible.
- **Gardien anti-distraction** (bouton ✋ à côté du minuteur) : après 30 secondes sur un site ou une app de ta liste (YouTube, Instagram, Facebook…), une pince sort de l'encoche, attrape l'onglet et l'emporte dans l'encoche. Pendant qu'il guette, un visage sous l'encoche suit ta souris et plisse les yeux sur un site de la liste. Clique sur la pince pour la chasser : elle revient 2 minutes plus tard, puis plus vite et plus fâchée, et la troisième fois elle ne se laisse plus faire. Le gardien s'active aussi tout seul pendant un Pomodoro (et, au choix, pendant un mode Concentration).
- **Écran de verrouillage** : un cadenas dans l'encoche qui s'ouvre au déverrouillage, les activités sous l'horloge, le lecteur de musique au-dessus de la photo de profil, et un son au choix. Une carte montre ce que fait Claude Code, et l'économiseur d'écran est remplacé par une scène Claude : son travail en direct, ou la mascotte endormie et les dernières sessions.

### Et aussi
- En haut à gauche de l'encoche ouverte : les AirPods et leur batterie, le **VPN** (avec un interrupteur) et l'iPad en second écran (**Sidecar**).
- **Mac éveillé** pendant que Claude travaille, et une **alerte** quand la mémoire est saturée, avec l'app qui en prend le plus.
- Une encoche sur **chaque écran**. Sur un écran externe, la largeur de l'encoche ouverte et la hauteur de l'Accueil se règlent ; par défaut, l'Accueil y prend la même part de la hauteur de l'écran que sur le Mac.
- Masquée quand une app est **en plein écran**, elle redescend avec la barre de menus quand la souris touche le haut de l'écran.
- **Réglages** (clic droit sur l'encoche → Réglages…), rangés par panneaux dans une barre latérale : style de l'encoche (noir, verre noir, Liquid Glass), onglets à afficher, activités, écran de verrouillage, l'état de chaque autorisation, et un **diagnostic** des mécanismes internes de macOS dont dépend Encoche.
- **Mises à jour** : Encoche cherche chaque jour une nouvelle version et propose de l'installer d'un clic (désactivable).
- **En français ou en anglais**, selon la langue du Mac.
- Très légère : environ 0,1 % de processeur au repos.

## Installation

Il faut **macOS 26** ou plus récent, sur un Mac Apple Silicon ou Intel.

### Depuis une version publiée

1. Télécharge **`Encoche-x.y.z.zip`** depuis la [dernière version](https://github.com/guillaumeprost/Encoche/releases/latest), ouvre-le et glisse **Encoche** dans le dossier **Applications**.
2. Ouvre Encoche. macOS refuse la première fois, car l'app n'est pas notarisée par Apple : clique sur **OK**.
3. Va dans **Réglages Système → Confidentialité et sécurité**, descends jusqu'à « Encoche a été bloquée » et clique sur **Ouvrir quand même**, puis confirme. C'est à faire une seule fois.
4. Encoche apparaît dans l'encoche. Elle te propose les autorisations au fur et à mesure (voir plus bas) et s'ajoute aux éléments d'ouverture du Mac (désactivable dans ses réglages).

Pour mettre à jour, clique sur **Installer** quand Encoche annonce une nouvelle version (ou dans ses réglages, section À propos). Elle télécharge la version publiée, vérifie qu'elle est signée par le même certificat, la met à la place de l'ancienne et se relance. Les autorisations sont conservées. Tu peux aussi remplacer l'app à la main.

### Depuis le code source

Il faut **Xcode 26** ou plus récent (lancé une fois, pour accepter sa licence) et [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/guillaumeprost/Encoche.git
cd Encoche
./scripts/create-signing-cert.sh   # une seule fois par Mac
./scripts/install.sh
```

- `create-signing-cert.sh` crée dans ton Trousseau le certificat « Notch Local Signing ». L'app garde ainsi la même identité d'un build à l'autre, et macOS conserve les autorisations accordées.
- `install.sh` vérifie ces prérequis, compile en Release pour ton Mac, ferme l'Encoche en cours, installe la nouvelle dans `/Applications` et la lance.

Pour mettre à jour : `git pull`, puis `./scripts/install.sh`.

### Claude Code (facultatif)

Pour les fonctions Claude, il faut [Claude Code](https://claude.com/claude-code), connecté à ton abonnement : Encoche passe par la commande `claude`, sans clé d'API. Tout le reste fonctionne sans.

### Autorisations

Encoche te guide pour chacune. Leur état est visible dans ses réglages.

| Autorisation | Pour quoi faire |
|---|---|
| **Accès complet au disque** | Lire les notifications des autres apps, les conversations de Messages et de WhatsApp, et le mode Concentration |
| **Accessibilité** | Touches volume et luminosité, lire et masquer les bannières de macOS, lire la file d'attente de Musique, couper la caméra ou quitter un appel Meet, coller une réponse dans une session Claude |
| **Calendrier** | L'agenda et les rappels de réunion |
| **Rappels** | Les rappels du jour, à cocher |
| **Automatisation** (Musique, Spotify, Messages, navigateur, Terminal, iTerm, Ghostty) | Piloter la musique, répondre dans Messages, retrouver l'onglet d'une vidéo ou d'un appel Meet, envoyer une réponse à une session Claude dans son terminal |
| **Bluetooth** | Annoncer la connexion des appareils |
| **Contacts** | La photo et le nom des expéditeurs de messages |
| **Micro** | Le vu-mètre pendant une visio ; rien n'est enregistré |

### Hooks Claude Code

Dans **Réglages → Claude Code → Installer les hooks**, Encoche ajoute ses hooks à `~/.claude/settings.json`. Une sauvegarde est faite dans `settings.json.notch-backup`. Les hooks envoient les événements des sessions à Encoche en local (`127.0.0.1:47823`). Rien ne sort du Mac.

Pour répondre à une session : dans Terminal, iTerm ou Ghostty, la réponse est tapée et envoyée dans le bon onglet. Dans Warp, qui ne se pilote pas, elle est collée : valide-la avec Entrée. Dans l'app Claude, elle part en arrière-plan dans la bonne conversation, sans quitter ce que tu fais ; si l'envoi échoue, l'app s'ouvre sur la conversation. Dans un éditeur, elle est collée et attend que tu appuies sur Entrée, car la bonne conversation ne peut pas être visée à coup sûr.

### Services en ligne

Ces fonctions interrogent un service public, sans compte ni clé :

- **Paroles** : [LRCLIB](https://lrclib.net) reçoit le titre, l'artiste, l'album et la durée du morceau.
- **Suite de l'album** (quand la file de Musique n'est pas lisible) : la recherche iTunes d'Apple reçoit le titre, l'artiste et l'album.
- **Pochettes animées** : la même recherche, puis la page de l'album sur Apple Music.
- **Mises à jour** (une fois par jour, désactivable) : l'API de GitHub est lue pour connaître la dernière version publiée. Rien n'est envoyé.
- **Icônes des sites** (YouTube, Meet…) : demandées directement au site concerné, une seule fois.
- **Météo** (si tu choisis une ville) : [Open-Meteo](https://open-meteo.com) reçoit le nom cherché, puis les coordonnées de la ville.

Ces services sont facultatifs et ne servent que si tu les relies. Les jetons que tu donnes à Encoche restent dans le trousseau :

- **Claude** : tes questions, et ce que tu lui confies (texte copié, fichier, invitation, notifications à résumer…), partent chez Anthropic par la commande `claude`, avec ton abonnement. Le briefing du matin aussi, s'il est activé. Tes quotas sont lus sur l'API d'Anthropic.
- **ClickUp** et **Sentry** : consultés avec ton jeton personnel.
- **ntfy** : reçoit les notifications envoyées à ton téléphone, sur le sujet et le serveur de ton choix.

Le suivi des pull requests passe par ta commande `gh`, avec ta connexion GitHub : rien ne sort du Mac par Encoche elle-même.

### Activités de tes scripts

Le serveur local d'Encoche (`127.0.0.1:47823`) accepte des activités en direct. Le plus simple est le script `scripts/encoche` (copie-le dans ton `PATH`) :

```bash
encoche run "Build iOS" -- xcodebuild -scheme App build   # activité le temps de la commande, ✓ ou ✗ à la fin
encoche start deploy "Déploiement" --symbol icloud.and.arrow.up --color purple
encoche progress deploy 0.6 "Envoi des fichiers"
encoche done deploy                                        # ou : encoche fail deploy "Timeout"
```

Ou directement en HTTP :

```bash
curl -X POST http://127.0.0.1:47823/activity -d '{"id":"tests","title":"Tests","progress":0.3,"color":"green"}'
```

Champs : `id` et `title` (obligatoires), `symbol` (un SF Symbol), `color` (`blue`, `green`, `orange`, `red`, `purple`, `pink`, `yellow`, `teal`, `gray`), `progress` (0 à 1), `detail`, `url` (ouvert d'un clic, `http`, `https` ou `file` seulement), `ttl` (secondes sans nouvelle avant de disparaître, 10 minutes par défaut) et `state` (`running`, `done`, `failed`, ou `end` pour la retirer sans rien dire). Une requête venue d'une page web (avec un en-tête `Origin`) est refusée.

### En cas de souci

- **Les notifications restent en bannières de macOS** : vérifie l'**Accès complet au disque** et l'**Accessibilité** dans les réglages d'Encoche. Il arrive que macOS perde sa base des notifications (dossier `~/Library/Group Containers/group.com.apple.usernoted/db2` vide) : Encoche lit alors les bannières elles-mêmes, et un redémarrage du Mac recrée la base.
- **Encoche ne se lance pas à l'ouverture de session** : vérifie qu'elle est cochée dans **Réglages Système → Général → Ouverture**, ou ouvre-la depuis Applications.
- **Une autorisation semble perdue après une mise à jour** : retire Encoche de la liste concernée dans **Confidentialité et sécurité**, puis rajoute-la.

### Désinstallation

1. Dans les réglages d'Encoche, panneau **Claude Code**, clique sur **Désinstaller les hooks** (sinon Claude Code continue d'appeler un serveur absent, sans conséquence).
2. Quitte Encoche (clic droit sur l'encoche → Quitter Encoche) et mets `/Applications/Encoche.app` à la corbeille.
3. Si tu veux effacer ses données (historiques, captures de l'Étagère) : le dossier `~/Library/Application Support/Notch`.
4. Depuis le code source, le certificat « Notch Local Signing » peut être supprimé dans Trousseaux d'accès.

### Limites connues

- La **file d'attente** de Musique est lue dans son panneau « File d'attente » : il doit être ouvert dans la fenêtre Musique (Encoche propose un bouton pour l'ouvrir). Spotify ne partage pas sa file.
- L'affichage sur l'**écran de verrouillage**, la file de Musique, le mode Concentration, les lecteurs autres que Musique et Spotify et les bannières de macOS reposent sur des mécanismes non documentés : une mise à jour de macOS peut les casser. Encoche te prévient alors une fois au lancement, et le panneau **Autorisations** de ses réglages (section Diagnostic) montre ce qui ne répond plus.
- Le masquage des notifications pendant un **partage d'écran** repose aussi sur un mécanisme non documenté de macOS.
- Les **mises à jour en un clic** ne marchent que pour une copie installée depuis une version publiée : une copie compilée depuis le code a son propre certificat, et se met à jour avec `git pull` puis `./scripts/install.sh`.
- Les lecteurs autres que Musique et Spotify passent par [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (licence BSD, copié dans `Vendor/`), qui donne accès au « À l'écoute » de macOS.

## Développement

L'app est écrite en **Swift 6** (vérification stricte de la concurrence, avertissements traités comme des erreurs) avec SwiftUI. Mêmes prérequis que l'installation depuis le code source.

```bash
./scripts/run.sh          # compile en Debug et relance l'app
./scripts/test.sh         # tests unitaires de la logique (NotchTests)
./scripts/format.sh       # met le code en forme (--check : vérifie seulement, comme la CI)
./scripts/install.sh      # compile en Release et installe dans /Applications
./scripts/release.sh      # version universelle zippée dans dist/, pour une Release GitHub
```

Les tests n'ouvrent ni serveur ni fenêtre, et ne touchent à aucun fichier réel : ils travaillent dans des dossiers temporaires et sur des presse-papier de test. La CI GitHub (`.github/workflows/ci.yml`) vérifie la mise en forme, compile et lance les tests à chaque push et pull request.

Les textes de l'interface sont écrits en français dans le code (littéraux SwiftUI et `String(localized:)`) et traduits en anglais dans `Notch/Localizable.xcstrings`. Pour traduire les nouveaux textes : `xcodebuild -exportLocalizations -localizationPath /tmp/loc -exportLanguage en`, compléter le `.xliff`, puis `xcodebuild -importLocalizations -localizationPath /tmp/loc/en.xcloc`. Les tests tournent toujours en français.

Le projet Xcode est généré par XcodeGen depuis `project.yml`. Ne modifie pas le `.xcodeproj` : il n'est pas versionné. La version de l'app (`CFBundleShortVersionString`) est aussi dans `project.yml`.

L'icône est dessinée par code. Pour la retoucher, modifie le script puis relance-le :

```bash
swift scripts/make-icon.swift
```

### Organisation

| Dossier | Contenu |
|---|---|
| `Notch/App` | Lancement, fenêtres de l'encoche, écrans et placement (`ScreenLayout`), plein écran, gestes (`NotchGestures`), audio (`AudioHardware`), réglages, mises à jour (`Updater`) |
| `Notch/UI` | Vue de l'encoche, onglets, forme |
| `Notch/Music` | Musique et Spotify, paroles, file d'attente |
| `Notch/Calendar` | Calendrier et rappels de réunion |
| `Notch/Clipboard` | Historique du presse-papier |
| `Notch/Home` | Accueil : colonnes, pile « À suivre » (`SmartStack`), météo, Sentry ; onglet Raccourcis |
| `Notch/Messages` | Onglet Messages : conversations d'iMessage, de WhatsApp, de Messenger et d'Instagram |
| `Notch/Shelf` | Étagère et captures d'écran |
| `Notch/Notifications` | Notifications macOS, bannières, historique |
| `Notch/Claude` | Questions à Claude, sessions Claude Code, réponses, règles « Toujours », hooks, suivi des PR (`ClaudePRWatch`) |
| `Notch/ClickUp` | Onglet ClickUp : tâches, création rapide (`ClickUpQuickAdd`), chrono, chat (`ClickUpChat`) et alertes d'échéance |
| `Notch/FocusGuard` | Gardien anti-distraction : la pince, son visage et quand elle sort (`FocusGuardTracker`) |
| `Notch/HUD` | Activités en direct (dont celles des scripts, `ExternalActivities`), téléchargements, Bluetooth, batterie, luminosité, caméra et micro, partage d'écran |
| `Notch/Volume` | Volume et touches du clavier |
| `Notch/LockScreen` | Écran de verrouillage |
| `Notch/Timer` | Minuteur et Pomodoro |
| `Notch/Settings` | Fenêtre de réglages : liste des panneaux (`SettingsPane`), un fichier par thème, diagnostic (`SystemHealth`) |
| `Notch/Reminders` | Rappels du jour |
| `NotchTests` | Tests unitaires (Swift Testing) |
| `Vendor/MediaRemoteAdapter` | Accès au « À l'écoute » de macOS (projet open source) |

Le code s'appelle encore `Notch` en interne (dossiers, cibles, identifiant `com.guillaumeprost.notch`). Garder l'identifiant permet à macOS de conserver les autorisations déjà accordées.
