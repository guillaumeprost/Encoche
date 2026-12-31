import SwiftUI

/// Claude Code : liaison, suivi des sessions et résumés.
struct ClaudeSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ClaudeCodeMonitor.self) private var claudeCode
    @Environment(ClaudeAsk.self) private var ask
    @Environment(ClaudeJournal.self) private var journal

    var body: some View {
        @Bindable var settings = settings
        Section("Liaison") {
            LabeledContent("Suivi des sessions") {
                if claudeCode.hooksInstalled {
                    Button("Désinstaller les hooks", role: .destructive) { claudeCode.uninstallHooks() }
                } else {
                    Button("Installer les hooks") { claudeCode.installHooks() }
                }
            }
            if let error = claudeCode.hooksError {
                Text(error).foregroundStyle(.orange)
            }
            LabeledContent("Questions rapides") {
                if ask.cliURL == nil {
                    StatusLabel(granted: false, text: String(localized: "Claude Code introuvable"))
                } else if ask.needsLogin {
                    StatusLabel(granted: false, text: String(localized: "Lance `claude` puis /login"))
                } else {
                    StatusLabel(granted: true, text: String(localized: "Via ton abonnement"))
                }
            }
        }
        Section("Sessions") {
            Picker(selection: $settings.sessionTerminal) {
                Text("Celui qui est ouvert").tag(SessionTerminal?.none)
                ForEach(SessionTerminal.installed) { Text($0.name).tag(SessionTerminal?.some($0)) }
            } label: {
                Text("Terminal des nouvelles sessions")
                if settings.sessionTerminal == .warp { Text("Dans Warp, la commande est collée : valide-la avec Entrée.") }
            }
            Toggle("Suivre la PR de chaque session (CI, commentaires)", isOn: $settings.claudePRWatch)
            Toggle("Alerte si deux sessions modifient le même fichier", isOn: $settings.conflictAlerts)
            Toggle("Reprendre après la limite d'utilisation", isOn: $settings.resumeAfterQuota)
        }
        Section("Résumés") {
            Toggle(isOn: $settings.claudeBriefing) {
                Text("Briefing du matin")
                Text("À la première ouverture du Mac avant midi : ta journée résumée par Claude (agenda, tâches ClickUp, rappels).")
            }
            Toggle("Journal en fin de journée", isOn: $settings.claudeJournal)
            Stepper("À partir de \(settings.claudeJournalHour) h", value: $settings.claudeJournalHour, in: 12...23)
                .disabled(!settings.claudeJournal)
            Button("Voir le journal du jour") { journal.show() }
        }
    }
}

/// En ton absence : veille, économiseur, retour, et téléphone.
struct AwaySettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Garder l'écran allumé pendant que Claude travaille", isOn: $settings.keepAwakeForClaude)
            Toggle("Aussi sur batterie", isOn: $settings.keepAwakeOnBattery)
            Toggle(isOn: $settings.screenOffWhenDone) {
                Text("Éteindre l'écran quand Claude a terminé")
                Text("Après 3 minutes, si tu n'as pas touché au Mac et qu'aucune vidéo ne tourne.")
            }
            Toggle("Prévenir des sessions coupées par la veille", isOn: $settings.sleepWarning)
        } header: {
            Text("Veille")
        } footer: {
            Text("Une reprise après la limite garde le Mac éveillé, écran éteint. Fermer l'écran du MacBook le met quand même en veille.")
        }
        Section("Économiseur d'écran") {
            Toggle(isOn: $settings.claudeScreenSaver) {
                Text("Claude en plein écran sur l'économiseur")
                Text("Tâche en cours, plan et temps écoulé ; les dernières sessions le reste du temps.")
            }
            Toggle("Plus sombre la nuit (22 h – 7 h)", isOn: $settings.screenSaverNightDim)
                .disabled(!settings.claudeScreenSaver)
        }
        Section("Prévenir") {
            Toggle("Son quand Claude t'attend ou termine en ton absence", isOn: $settings.awaySound)
            Toggle("Résumé à ton retour", isOn: $settings.awaySummary)
        }
        PhoneSettingsSection()
    }
}

/// Notifications sur le téléphone (ntfy), et réponses à distance sur un sujet protégé.
private struct PhoneSettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ClaudePhone.self) private var phone
    @State private var token = ""
    @State private var replyToken = ""
    @State private var checking = false

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle(isOn: $settings.phoneNotifications) {
                Text("Prévenir mon téléphone pendant mon absence")
                Text("Le nom du projet et ce que Claude demande, dans l'app ntfy.")
            }
            // Les boutons déjà envoyés ne valent plus rien.
            .onChange(of: [settings.phoneServer, settings.phoneTopic]) { phone.revoke() }
            .onChange(of: [settings.phoneApprovals, settings.phoneNotifications]) { phone.revoke() }
            if settings.phoneNotifications {
                Group {
                    TextField("Serveur", text: $settings.phoneServer)
                    HStack {
                        TextField("Sujet", text: $settings.phoneTopic)
                        Button("Générer") { settings.phoneTopic = ClaudePhonePush.randomTopic() }
                        Button("Tester") {
                            phone.push(title: "Encoche", body: String(localized: "Les notifications de Claude arriveront ici."))
                        }
                        .disabled(ClaudePhonePush.url(server: settings.phoneServer, topic: settings.phoneTopic) == nil)
                    }
                }
                .disabled(checking)
            }
        } header: {
            Text("Téléphone")
        } footer: {
            if settings.phoneNotifications {
                Text(
                    "Abonne-toi au même sujet dans l'app ntfy. Sur ntfy.sh, quiconque connaît le sujet peut lire les messages : garde un sujet généré."
                )
            }
        }
        if settings.phoneNotifications {
            Section {
                Toggle("Répondre aux autorisations depuis le téléphone", isOn: $settings.phoneApprovals)
                    .disabled(checking)
                if settings.phoneApprovals {
                    Group {
                        tokenField(String(localized: "Jeton d'accès ntfy"), text: $token, isSaved: phone.hasToken, kind: .main)
                        tokenField(
                            String(localized: "Jeton de réponse (écriture seule)"), text: $replyToken, isSaved: phone.hasReplyToken,
                            kind: .reply)
                        HStack {
                            Label(phone.protection.label, systemImage: phone.protection == .protected ? "lock.fill" : "lock.open")
                                .foregroundStyle(phone.protection == .protected ? .green : .secondary)
                            Spacer()
                            Button("Vérifier") { run { await phone.verify() } }
                        }
                    }
                    .disabled(checking)
                }
            } footer: {
                if settings.phoneApprovals {
                    Text(
                        "Il faut un sujet protégé par un jeton (ton propre serveur, ou un sujet réservé), et un second du même nom suivi de « -reponse ». Les boutons contiennent le jeton de réponse : il doit seulement pouvoir écrire sur « -reponse ». Il est inutile si ce sujet est ouvert à tous en écriture seule.\n\nSeuls les lectures et modifications dans le projet, les tests et la compilation peuvent être autorisés ; le reste peut seulement être refusé."
                    )
                }
            }
        }
    }

    private func tokenField(_ title: String, text: Binding<String>, isSaved: Bool, kind: ClaudePhone.TokenKind) -> some View {
        HStack {
            SecureField(isSaved ? String(localized: "\(title) : enregistré") : title, text: text)
            Button("Enregistrer") {
                run {
                    await phone.setToken(text.wrappedValue, as: kind)
                    text.wrappedValue = ""
                    if phone.protection == .unknown { await phone.verify() }
                }
            }
            .disabled(text.wrappedValue.isEmpty)
            if isSaved { Button("Effacer") { run { await phone.setToken("", as: kind) } } }
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        checking = true
        Task {
            await action()
            checking = false
        }
    }
}
