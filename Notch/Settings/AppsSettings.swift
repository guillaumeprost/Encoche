import SwiftUI

/// WhatsApp et Messages : non lus dans l'encoche ouverte, vocaux, et réponses toutes faites.
struct MessagesSettings: View {
    @Environment(AppSettings.self) private var settings
    @State private var newReply = ""

    var body: some View {
        @Bindable var settings = settings
        Section("Non lus dans l'encoche ouverte") {
            Toggle("WhatsApp", isOn: $settings.showWhatsAppChip)
            Toggle("Messages", isOn: $settings.showMessagesChip)
        }
        Section {
            Toggle(isOn: $settings.transcribeVoiceNotes) {
                Text("Transcrire les vocaux")
                Text("Sur le Mac : rien n'est envoyé.")
            }
        }
        Section {
            ForEach(settings.whatsAppQuickReplies, id: \.self) { reply in
                RemovableRow(title: reply, symbol: "text.bubble") { settings.whatsAppQuickReplies.removeAll { $0 == reply } }
            }
            HStack {
                TextField("Ajouter une réponse rapide", text: $newReply, prompt: Text("Ajouter une réponse rapide"))
                    .fieldInRow()
                    .onSubmit(add)
                Button("Ajouter", action: add)
                    .disabled(trimmed.isEmpty || settings.whatsAppQuickReplies.contains(trimmed))
            }
            if settings.whatsAppQuickReplies != AppSettings.defaultQuickReplies {
                Button("Rétablir les réponses par défaut") {
                    settings.whatsAppQuickReplies = AppSettings.defaultQuickReplies
                }
            }
        } header: {
            Text("Réponses rapides")
        } footer: {
            Text(
                "Au survol d'un message, un clic les envoie. Dans les groupes, seulement avec Messages. macOS demande une fois d'autoriser Encoche à piloter Messages."
            )
        }
    }

    private var trimmed: String { newReply.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        guard !trimmed.isEmpty, !settings.whatsAppQuickReplies.contains(trimmed) else { return }
        settings.whatsAppQuickReplies.append(trimmed)
        newReply = ""
    }
}

/// Musique et vidéo : annonce des morceaux, pubs YouTube.
struct MusicSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SettingsNavigation.self) private var navigation

    var body: some View {
        @Bindable var settings = settings
        Section("Musique") {
            Toggle("Titre du morceau suivant", isOn: $settings.showTrackChanges)
        }
        Section {
            Toggle("Passer les pubs YouTube automatiquement", isOn: $settings.autoSkipYouTubeAds)
            if settings.autoSkipYouTubeAds, !navigation.accessibilityGranted { AccessibilityPermissionRow() }
        } header: {
            Text("YouTube")
        } footer: {
            Text(
                "Dans Safari ou Chrome, avec « Autoriser le JavaScript des Apple Events » activé dans les réglages Développeur du navigateur. Sinon, le bouton « Passer la pub » apparaît dans l'onglet Musique."
            )
        }
    }
}

/// Visio : micro et mode visio.
struct CallSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MeetingController.self) private var meeting

    var body: some View {
        @Bindable var settings = settings
        Section("Micro") {
            Toggle(
                isOn: Binding(
                    get: { settings.muteShortcut },
                    set: {
                        settings.muteShortcut = $0
                        meeting.setShortcutEnabled($0)
                    }
                )
            ) {
                Text("Raccourci ⌃⌥M pour couper le micro")
                Text("Micro coupé, garde-le enfoncé pour parler le temps de l'appui.")
            }
            Toggle("Vu-mètre du micro", isOn: $settings.micLevelMeter)
        }
        Section("Pendant l'appel") {
            Toggle(isOn: $settings.callMode) {
                Text("Mode visio automatique")
                Text("Met la musique en pause et range les notifications sans les afficher.")
            }
        }
    }
}

/// Gardien anti-distraction : les sites et apps qu'il vient fermer.
struct FocusGuardSettings: View {
    @Environment(FocusGuard.self) private var focusGuard
    @Environment(SettingsNavigation.self) private var navigation
    @State private var newSite = ""

    var body: some View {
        @Bindable var focusGuard = focusGuard
        Section {
            Toggle("Activer le gardien", isOn: $focusGuard.isEnabled)
            Toggle("Pendant un Pomodoro", isOn: $focusGuard.duringPomodoro)
            Toggle("Pendant un mode Concentration", isOn: $focusGuard.duringFocus)
            if focusGuard.isEnabled || focusGuard.duringPomodoro || focusGuard.duringFocus, !navigation.accessibilityGranted {
                AccessibilityPermissionRow()
            }
        } footer: {
            Text(
                "Après 30 secondes sur un site ou une app de la liste, une pince sort de l'encoche pour fermer l'onglet ou l'app. Clique dessus pour la chasser : la troisième fois, elle ne se laisse plus faire."
            )
        }
        Section("Sites") {
            ForEach(focusGuard.blockedSites, id: \.self) { site in
                RemovableRow(title: site, symbol: "globe") { focusGuard.blockedSites.removeAll { $0 == site } }
            }
            HStack {
                TextField("Ajouter un site (reddit.com…)", text: $newSite, prompt: Text("Ajouter un site (reddit.com…)"))
                    .fieldInRow()
                    .onSubmit(addSite)
                Button("Ajouter", action: addSite)
                    .disabled(FocusGuardRules.normalizedDomain(newSite) == nil)
            }
        }
        Section("Apps") {
            ForEach(focusGuard.blockedApps, id: \.self) { bundleID in
                RemovableRow(title: FocusGuard.appName(bundleID), symbol: "app") {
                    focusGuard.blockedApps.removeAll { $0 == bundleID }
                }
            }
            Menu("Ajouter une app ouverte") {
                ForEach(focusGuard.candidateApps, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier ?? "?") {
                        if let id = app.bundleIdentifier { focusGuard.addApp(id) }
                    }
                }
            }
        }
    }

    private func addSite() {
        if focusGuard.addSite(newSite) { newSite = "" }
    }
}

/// ClickUp : le jeton personnel de l'API, gardé dans le Trousseau.
struct ClickUpSettingsSection: View {
    @Environment(ClickUpController.self) private var clickUp
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        @Bindable var clickUp = clickUp
        Section {
            if clickUp.hasToken {
                LabeledContent("Compte") {
                    if case .failed(let message) = clickUp.state {
                        StatusLabel(granted: false, text: message)
                    } else {
                        StatusLabel(granted: true, text: clickUp.userName ?? String(localized: "Relié"))
                    }
                }
                Toggle("Prévenir 5 min avant l'heure d'une tâche", isOn: $settings.clickUpDueAlerts)
                Toggle(isOn: $clickUp.worksWithoutApp) {
                    Text("Même quand l'app ClickUp est fermée")
                    Text("L'onglet et la colonne de l'Accueil restent là ; les tâches s'ouvrent sur le site.")
                }
                Button("Délier ClickUp", role: .destructive) { clickUp.removeToken() }
            } else {
                LabeledContent {
                    Button("Obtenir un jeton…", action: clickUp.openTokenPage)
                } label: {
                    Text("Jeton d'API personnel")
                    Text("Dans ClickUp : Réglages → Apps → API Token (commence par « pk_ »).")
                }
                TokenField(placeholder: "pk_…", save: clickUp.setToken)
            }
        } header: {
            Text("ClickUp")
        } footer: {
            Text("Tes tâches, leur activité et le chat dans un onglet, et les tâches du jour sur l'Accueil.")
        }
    }
}

/// Sentry : le jeton personnel, et l'état du compte.
struct SentrySettingsSection: View {
    @Environment(SentryWatch.self) private var sentry

    var body: some View {
        Section {
            if sentry.hasToken {
                LabeledContent("Compte") {
                    switch sentry.state {
                    case .failed(let message): StatusLabel(granted: false, text: message)
                    case .ready:
                        StatusLabel(
                            granted: true,
                            text: sentry.organizationNames.isEmpty
                                ? String(localized: "Relié") : sentry.organizationNames.joined(separator: ", "))
                    case .idle, .loading: ProgressView().controlSize(.small)
                    }
                }
                Button("Délier Sentry", role: .destructive) { sentry.removeToken() }
            } else {
                LabeledContent {
                    Button("Obtenir un jeton…", action: sentry.openTokenPage)
                } label: {
                    Text("Jeton d'API personnel")
                    Text("Avec les droits « org:read », « project:read » et « event:read ».")
                }
                TokenField(placeholder: "sntryu_…", save: sentry.setToken)
            }
        } header: {
            Text("Sentry")
        } footer: {
            Text("Les nouveaux problèmes du jour et ceux en hausse, dans « À suivre ».")
        }
    }
}
