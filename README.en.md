<p align="center">
  <img src="docs/icon.png" width="128" alt="Encoche icon">
</p>

<h1 align="center">Encoche</h1>

<p align="center">
  Your MacBook's notch becomes a little Dynamic Island:<br>
  music, calendar, notifications, Claude and live activities, right under your mouse.
</p>

🇫🇷 [Version française](README.md) · 📖 [Wiki: the full guide (in French)](https://github.com/guillaumeprost/Encoche/wiki)

<p align="center">
  <img src="docs/screenshots/en/home.jpg" alt="The open notch on Home: music, agenda, Up next stack and Claude field">
</p>

---

Encoche lives in your screen's notch. Black at the top to blend in with the Mac's own notch, it opens into smoked glass when you hover over it. On a screen without a notch (an external display), it simulates one.

## Features

### In the open notch

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/messages.jpg" alt="Messages tab: latest conversations"></td>
    <td width="50%"><img src="docs/screenshots/en/claude.jpg" alt="Claude tab: a Claude Code session at work"></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/music.jpg" alt="Music tab: the player and synced lyrics"></td>
    <td width="50%"><img src="docs/screenshots/en/clickup.jpg" alt="ClickUp tab: today's tasks"></td>
  </tr>
</table>

- **Home**: the current track with its controls, today's agenda, the **Up next** stack and a field to ask Claude a question. You can reorder the columns, and up to 4 favorite shortcuts show at the bottom. Up next gathers what needs your attention: messages (iMessage, WhatsApp, Messenger), mail, a meeting about to start, Claude waiting, PRs, Sentry issues, reminders and ClickUp tasks. The **Messages** tab, also next to Up next, lists your latest iMessage, WhatsApp, Messenger and Instagram conversations, with photos and quick replies (Messenger and Instagram: read by a personal companion app, no replies; without it, only Messenger messages that sent a notification). An item can be put off until **later** (1 hour or tomorrow morning), and a PR or Sentry issue handed over to **Claude Code**.
- **Calendar**: the month on the left, the chosen day's agenda on the right, with buttons to join video calls.
- **Reminders**: today's and overdue reminders, ready to tick off right in the notch.
- **Music**: the player (Music, Spotify, and also YouTube in the browser, Deezer, Podcasts…), and your choice of **synced lyrics** (the line being sung is highlighted, and a click jumps to it) or Music's **Up Next queue**. Albums that have one show their Apple Music **animated cover art**. The microphone button turns on **karaoke mode**: the line being sung appears under the closed notch.
- **Shortcuts**: one tile per shortcut in the "Encoche" folder of the Shortcuts app (turn on a light, run a scene…).
- **Shelf**: the files you drop on the notch, those received over AirDrop and your latest screenshots, ready to drag wherever you like or send over AirDrop. Right-click to have Claude describe or summarize them.
- **Clipboard**: the history of what you copied (text, images, files), with items you can pin. Passwords from password managers are ignored. Right-click to **ask Claude**: explain, translate or correct a text, understand an error, describe an image or summarize a file.
- **ClickUp** (when the ClickUp app is open, or always, your choice): your overdue, today's and in-progress tasks, to finish with one click. The creation field understands the date, time, priority and list: "Review the PR tomorrow 2pm !urgent #Mobile" (also "friday", "24/12", "in 2 weeks", "no date"). Right-click a task to **change its status**, **postpone** it (to a specific date and time if needed), start a **Pomodoro timed in ClickUp** (the timer follows the timer's pause and end) or a simple stopwatch, and hand it to **Claude**: summarize it, **split it into subtasks** you can tick before they're created, or **start a Claude Code session** on it in one of your projects. The **Activity** section shows the latest comment on each task and flags when you're mentioned. The **Chat** section lists your channels and direct messages, with their latest messages and a field to reply. An alert warns you a few minutes before a task is due, and a ClickUp error shows at the top of the tab instead of going unnoticed. The API token is set in Settings and stays in the Keychain.
- **Notifications**: the notification history, kept across restarts, and a button to **summarize it with Claude**.
- **Claude**: your token usage for the day and the week (broken down by project and by model on hover; a click shows your quotas and the **last 30 days' history**, day by day and by project), your 5 latest Claude Code sessions, with their progress, their agents, their conversation and how long they've been working, plus context fill and tokens used by each session, a field to **reply to a session** (drop a file on the session to attach it to your message, or right-click on the Shelf and the clipboard → "Send to Claude Code"), **start a Claude Code session** in one of your projects (new Terminal, iTerm, Ghostty or Warp tab) or ask a quick question. While a session is working, the clock in the field **queues** your request: it goes out when Claude is done, unless it asks you a question. The moon **puts the Mac to sleep** once everything is finished. When a task ends, the notification gives a recap (files changed, lines, tests). A file-edit request shows the changed lines before you approve it, and the notch warns you when your 5-hour or weekly quota goes past 80% then 95%.

Every tab except Home can be **turned off** in **Settings → Tabs**. A tab you turn off leaves the bar, but still opens if an action leads to it (a dropped file, a click on a Claude notification).

When music is loaded, a mini cover with play/pause and next shows at the top right, next to the **timer** button (Pomodoro, break, 1 to 60 minutes). **Drag a file onto the notch** to drop it on the Shelf.

### Around the closed notch

<p align="center">
  <img src="docs/screenshots/en/closed.jpg" alt="Live activities around the closed notch">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/en/permission.jpg" alt="A Claude Code permission request, to allow or deny from the notch"></td>
    <td width="50%"><img src="docs/screenshots/en/message.jpg" alt="A WhatsApp message with a reply field and ready-made answers"></td>
  </tr>
</table>

- **Live activities**: music, Claude Code at work (the little Claude Code character trots along on a command, looks up when it thinks, sweeps over the lines when it reads, types with both arms when it writes, shades its eyes when it searches the web and squashes down when it compacts), timer and Pomodoro, a meeting in less than 10 minutes, Focus mode, downloads, camera and microphone. The notch grows a little, and a second activity shows in a **bubble** beside it, like on iPhone.
- **iPhone-style notifications**: all of the Mac's notifications show in the notch instead of macOS banners, on the main screen. On hover they expand and offer to dismiss; a click opens the app and dismisses the notification. When your screen is being **shared or recorded** (video call, screen capture), they show only the app name: no sender, no message, no photo.
- **WhatsApp and Messages**: the sender's photo, a preview of photos and videos, a player for **voice messages** and their transcript, made on the Mac. On hover, reply or send a ready-made answer.
- **Activities from your scripts**: any program can show an activity in the notch (build, tests, deployment…) with the [`scripts/encoche`](scripts/encoche) script or a simple `curl` (see below).
- **Claude Code**: when Claude asks for permission or asks a question, you **answer from the notch**. When it leaves plan mode, the notch shows its **plan**: **Read**, **Refine** (it keeps planning) or **Approve** (in the Claude tab, also "Approve, auto-accept edits"). It warns you when a session's **context** goes past 85%, with a button to compact it. **Always** allows a rule for the project (command prefix, domain, tool), shown before you click and never offered for `rm`, `sudo`, `kill` or a command that launches another one (`env`, `bash -c`, `xargs`…). A **+N** button moves on to the requests waiting behind, a click on the notification opens the session in the notch, and the **stop** button (two clicks) interrupts it like Escape. Its suggested replies at the end of a task become buttons. No notification when you're already in the session's app (Claude app, terminal).
- **Pull requests**: the notch tracks the PR of each session's branch (using the `gh` command) and tells you when it opens, when **CI passes or fails**, when someone **comments** on it and when it's **merged**. On a failure or a comment, **Have Claude fix it** sends the work back to the session. The PR's badge (✓, ✗ or in progress) shows next to the session.
- **Claude without you**: a session stopped by the usage limit **resumes** when the limit is lifted (if that's within 6 hours). The notch warns you when **two sessions edit the same file**, and in the evening shows the **log** of Claude's work by project. With an ntfy topic protected by a token, you can **answer permission requests from your phone**: allow reads and edits in the project (if they fit entirely in the notification), tests and builds, and deny the rest. The buttons never contain that token: either a second token, limited to write access on the "-reponse" topic, or none if that topic is open to everyone for write-only.
- **Morning briefing**: the first time you open the Mac before noon, Claude summarizes your day (calendar, ClickUp tasks, reminders). Can be turned off in Settings.
- **Invitations**: an invitation received in Calendar shows with **Decline**, **Maybe** and **Accept**. With no answer, it leaves the notch after a few seconds but keeps its buttons in the Notifications tab.
- **Meetings**: a reminder one minute before, with a **Prepare** button (Claude summarizes the invitation and suggests questions) and a **Join** button for Meet, Zoom, Teams, Webex, FaceTime or Whereby. During the call, the open notch offers to **mute the microphone**, **turn off the camera** (Meet, Zoom, Teams) and **leave the call**. **⌃⌥M** mutes the microphone from anywhere (hold it to talk for as long as you press), a level meter shows that you're being heard, and **call mode** pauses the music and files notifications away without showing them.
- **Volume, brightness, battery**: shown under the notch, without hiding the current activity.
- **Trackpad gestures**: on the notch, two fingers left or right change track, up or down adjust the volume (a mouse wheel works too).
- **Bluetooth devices**: AirPods, headphones or keyboards that connect, with their battery level, and a warning when AirPods or headphones run low.
- **Distraction guard** (✋ button next to the timer): after 30 seconds on a site or app from your list (YouTube, Instagram, Facebook…), a claw comes out of the notch, grabs the tab and carries it into the notch. While it's watching, a face under the notch follows your mouse and squints on a site from the list. Click the claw to shoo it away: it comes back 2 minutes later, then faster and angrier, and the third time it won't be pushed around anymore. The guard also turns on by itself during a Pomodoro (and, if you choose, during a Focus mode).
- **Lock screen**: a padlock in the notch that opens when you unlock, activities under the clock, the music player above the profile picture, and a sound of your choice. A card shows what Claude Code is doing, and the screen saver is replaced by a Claude scene: its work live, or the sleeping mascot and the latest sessions.

### And also
- At the top left of the open notch: AirPods and their battery, the **VPN** (with a switch) and the iPad as a second display (**Sidecar**).
- The **Mac stays awake** while Claude works, and an **alert** tells you when memory is full, naming the app that uses the most.
- A notch on **every screen**. On an external display, you can set the open notch's width and Home's height; by default, Home takes the same share of the screen's height as on the Mac.
- Hidden when an app is **full screen**; it comes back down with the menu bar when the mouse touches the top of the screen.
- **Settings** (right-click the notch → Settings…), arranged in panes with a sidebar: notch style (black, black glass, Liquid Glass), which tabs to show, activities, lock screen, the status of each permission, and **diagnostics** for the internal macOS mechanisms Encoche depends on.
- **Updates**: Encoche checks for a new version every day and offers to install it in one click (can be turned off).
- **In French or English**, depending on the Mac's language.
- Very light: about 0.1% CPU at rest.

## Installation

You need **macOS 26** or later, on an Apple Silicon or Intel Mac.

### From a published release

1. Download **`Encoche-x.y.z.zip`** from the [latest release](https://github.com/guillaumeprost/Encoche/releases/latest), open it and drag **Encoche** into the **Applications** folder.
2. Open Encoche. macOS refuses the first time, because the app isn't notarized by Apple: click **OK**.
3. Go to **System Settings → Privacy & Security**, scroll down to "Encoche was blocked" and click **Open Anyway**, then confirm. You only have to do this once.
4. Encoche appears in the notch. It offers you the permissions as you go (see below) and adds itself to the Mac's login items (can be turned off in its settings).

To update, click **Install** when Encoche announces a new version (or in its settings, About section). It downloads the published version, checks that it's signed with the same certificate, replaces the old one and relaunches. Permissions are kept. You can also replace the app by hand.

### From source

You need **Xcode 26** or later (launched once, to accept its license) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/guillaumeprost/Encoche.git
cd Encoche
./scripts/create-signing-cert.sh   # once per Mac
./scripts/install.sh
```

- `create-signing-cert.sh` creates the "Notch Local Signing" certificate in your Keychain. That way the app keeps the same identity from one build to the next, and macOS keeps the permissions you've granted.
- `install.sh` checks these prerequisites, builds in Release for your Mac, quits the running Encoche, installs the new one in `/Applications` and launches it.

To update: `git pull`, then `./scripts/install.sh`.

### Claude Code (optional)

For the Claude features, you need [Claude Code](https://claude.com/claude-code), signed in to your subscription: Encoche goes through the `claude` command, with no API key. Everything else works without it.

### Permissions

Encoche guides you through each one. Their status is visible in its settings.

| Permission | What it's for |
|---|---|
| **Full Disk Access** | Reading other apps' notifications, Messages and WhatsApp conversations, and the Focus mode |
| **Accessibility** | Volume and brightness keys, reading and hiding macOS banners, reading the Music queue, turning off the camera or leaving a Meet call, pasting a reply into a Claude session |
| **Calendar** | The agenda and meeting reminders |
| **Reminders** | Today's reminders, to tick off |
| **Automation** (Music, Spotify, Messages, browser, Terminal, iTerm, Ghostty) | Controlling music, replying in Messages, finding the tab of a video or a Meet call, sending a reply to a Claude session in its terminal |
| **Bluetooth** | Announcing device connections |
| **Contacts** | The photo and name of people who message you |
| **Microphone** | The level meter during a call; nothing is recorded |

### Claude Code hooks

In **Settings → Claude Code → Install hooks**, Encoche adds its hooks to `~/.claude/settings.json`. A backup is made in `settings.json.notch-backup`. The hooks send session events to Encoche locally (`127.0.0.1:47823`). Nothing leaves the Mac.

To reply to a session: in Terminal, iTerm or Ghostty, the reply is typed and sent in the right tab. In Warp, which can't be scripted, it's pasted: press Return to send it. In the Claude app, it's sent in the background to the right conversation, without leaving what you're doing; if that fails, the app opens on the conversation. In an editor, it's pasted and waits for you to press Return, because the right conversation can't be targeted with certainty.

### Online services

These features query a public service, with no account or key:

- **Lyrics**: [LRCLIB](https://lrclib.net) receives the track's title, artist, album and duration.
- **Rest of the album** (when the Music queue isn't readable): Apple's iTunes search receives the title, artist and album.
- **Animated cover art**: the same search, then the album's page on Apple Music.
- **Updates** (once a day, can be turned off): the GitHub API is read to find the latest published version. Nothing is sent.
- **Site icons** (YouTube, Meet…): requested directly from the site itself, only once.
- **Weather** (if you pick a city): [Open-Meteo](https://open-meteo.com) receives the name you search for, then the city's coordinates.

These services are optional and only used if you connect them. The tokens you give Encoche stay in the Keychain:

- **Claude**: your questions, and whatever you hand over to it (copied text, file, invitation, notifications to summarize…), go to Anthropic through the `claude` command, with your subscription. So does the morning briefing, if it's on. Your quotas are read from Anthropic's API.
- **ClickUp** and **Sentry**: accessed with your personal token.
- **ntfy**: receives the notifications sent to your phone, on the topic and server you choose.

Pull request tracking goes through your `gh` command, with your GitHub login: nothing leaves the Mac through Encoche itself.

### Activities from your scripts

Encoche's local server (`127.0.0.1:47823`) accepts live activities. The easiest way is the `scripts/encoche` script (copy it into your `PATH`):

```bash
encoche run "Build iOS" -- xcodebuild -scheme App build   # activity for the duration of the command, ✓ or ✗ at the end
encoche start deploy "Deploy" --symbol icloud.and.arrow.up --color purple
encoche progress deploy 0.6 "Uploading files"
encoche done deploy                                        # or: encoche fail deploy "Timeout"
```

Or directly over HTTP:

```bash
curl -X POST http://127.0.0.1:47823/activity -d '{"id":"tests","title":"Tests","progress":0.3,"color":"green"}'
```

Fields: `id` and `title` (required), `symbol` (an SF Symbol), `color` (`blue`, `green`, `orange`, `red`, `purple`, `pink`, `yellow`, `teal`, `gray`), `progress` (0 to 1), `detail`, `url` (opened on click, `http`, `https` or `file` only), `ttl` (seconds without news before it disappears, 10 minutes by default) and `state` (`running`, `done`, `failed`, or `end` to remove it without a word). A request coming from a web page (with an `Origin` header) is refused.

### Troubleshooting

- **Notifications stay as macOS banners**: check **Full Disk Access** and **Accessibility** in Encoche's settings. Sometimes macOS loses its notifications database (`~/Library/Group Containers/group.com.apple.usernoted/db2` folder empty): Encoche then reads the banners themselves, and restarting the Mac recreates the database.
- **Encoche doesn't launch at login**: check that it's ticked in **System Settings → General → Login Items**, or open it from Applications.
- **A permission seems lost after an update**: remove Encoche from the relevant list in **Privacy & Security**, then add it back.

### Uninstalling

1. In Encoche's settings, **Claude Code** pane, click **Uninstall hooks** (otherwise Claude Code keeps calling a missing server, harmlessly).
2. Quit Encoche (right-click the notch → Quit Encoche) and move `/Applications/Encoche.app` to the Trash.
3. If you want to erase its data (histories, Shelf screenshots): the `~/Library/Application Support/Notch` folder.
4. If built from source, the "Notch Local Signing" certificate can be deleted in Keychain Access.

### Known limitations

- The Music **queue** is read from its "Up Next" panel: it must be open in the Music window (Encoche offers a button to open it). Spotify doesn't share its queue.
- The display on the **lock screen**, the Music queue, Focus mode, players other than Music and Spotify, and macOS banners rely on undocumented mechanisms: a macOS update may break them. Encoche then warns you once at launch, and the **Permissions** pane of its settings (Diagnostics section) shows what no longer responds.
- Hiding notifications during **screen sharing** also relies on an undocumented macOS mechanism.
- **One-click updates** only work for a copy installed from a published release: a copy built from source has its own certificate, and updates with `git pull` then `./scripts/install.sh`.
- Players other than Music and Spotify go through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD license, copied into `Vendor/`), which gives access to macOS's "Now Playing".

## Development

The app is written in **Swift 6** (strict concurrency checking, warnings treated as errors) with SwiftUI. Same prerequisites as installing from source.

```bash
./scripts/run.sh          # builds in Debug and relaunches the app
./scripts/test.sh         # unit tests of the logic (NotchTests)
./scripts/format.sh       # formats the code (--check: only checks, like CI)
./scripts/install.sh      # builds in Release and installs in /Applications
./scripts/release.sh      # zipped universal build in dist/, for a GitHub Release
```

The tests open no server or window, and touch no real file: they work in temporary folders and on test pasteboards. GitHub CI (`.github/workflows/ci.yml`) checks formatting, builds and runs the tests on every push and pull request.

The interface texts are written in French in the code (SwiftUI literals and `String(localized:)`) and translated into English in `Notch/Localizable.xcstrings`. To translate new texts: `xcodebuild -exportLocalizations -localizationPath /tmp/loc -exportLanguage en`, complete the `.xliff`, then `xcodebuild -importLocalizations -localizationPath /tmp/loc/en.xcloc`. The tests always run in French.

The Xcode project is generated by XcodeGen from `project.yml`. Don't edit the `.xcodeproj`: it isn't versioned. The app's version (`CFBundleShortVersionString`) is also in `project.yml`.

The icon is drawn in code. To touch it up, edit the script then rerun it:

```bash
swift scripts/make-icon.swift
```

### Layout

| Folder | Contents |
|---|---|
| `Notch/App` | Launch, notch windows, screens and placement (`ScreenLayout`), full screen, gestures (`NotchGestures`), audio (`AudioHardware`), settings, updates (`Updater`) |
| `Notch/UI` | The notch view, tabs, shape |
| `Notch/Music` | Music and Spotify, lyrics, queue |
| `Notch/Calendar` | Calendar and meeting reminders |
| `Notch/Clipboard` | Clipboard history |
| `Notch/Home` | Home: columns, the Up next stack (`SmartStack`), weather, Sentry; Shortcuts tab |
| `Notch/Messages` | Messages tab: iMessage, WhatsApp, Messenger and Instagram conversations |
| `Notch/Shelf` | Shelf and screenshots |
| `Notch/Notifications` | macOS notifications, banners, history |
| `Notch/Claude` | Questions to Claude, Claude Code sessions, replies, "Always" rules, hooks, PR tracking (`ClaudePRWatch`) |
| `Notch/ClickUp` | ClickUp tab: tasks, quick add (`ClickUpQuickAdd`), timer, chat (`ClickUpChat`) and due-date alerts |
| `Notch/FocusGuard` | Distraction guard: the claw, its face and when it comes out (`FocusGuardTracker`) |
| `Notch/HUD` | Live activities (including those from scripts, `ExternalActivities`), downloads, Bluetooth, battery, brightness, camera and microphone, screen sharing |
| `Notch/Volume` | Volume and keyboard keys |
| `Notch/LockScreen` | Lock screen |
| `Notch/Timer` | Timer and Pomodoro |
| `Notch/Settings` | Settings window: list of panes (`SettingsPane`), one file per theme, diagnostics (`SystemHealth`) |
| `Notch/Reminders` | Today's reminders |
| `NotchTests` | Unit tests (Swift Testing) |
| `Vendor/MediaRemoteAdapter` | Access to macOS's "Now Playing" (open source project) |

The code is still called `Notch` internally (folders, targets, the `com.guillaumeprost.notch` identifier). Keeping the identifier lets macOS keep the permissions already granted.
