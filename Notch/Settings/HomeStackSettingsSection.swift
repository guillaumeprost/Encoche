import SwiftUI

/// Accueil : l'ordre des colonnes, et quand les montrer.
struct HomeColumnsSettingsSection: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            ForEach(Array(settings.homeOrder.enumerated()), id: \.element) { index, column in
                LabeledContent {
                    HStack {
                        switch column {
                        case .music: visibilityPicker($settings.homeMusic)
                        case .calendar: visibilityPicker($settings.homeCalendar)
                        case .stack: Text("Toujours").foregroundStyle(.secondary)
                        }
                        moveButton("chevron.up", help: String(localized: "Monter"), from: index, to: index - 1)
                        moveButton("chevron.down", help: String(localized: "Descendre"), from: index, to: index + 1)
                    }
                } label: {
                    Text(column.label)
                }
            }
        } header: {
            Text("Accueil · Colonnes")
        } footer: {
            Text(
                "De haut en bas ici, de gauche à droite dans l'encoche. Pour ajouter un raccourci à l'Accueil (4 au plus), clic droit dessus dans l'onglet Raccourcis."
            )
        }
    }

    private func visibilityPicker(_ selection: Binding<HomeColumn.Visibility>) -> some View {
        Picker("Afficher", selection: selection) {
            ForEach(HomeColumn.Visibility.allCases) { Text($0.label).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func moveButton(_ symbol: String, help: String, from index: Int, to target: Int) -> some View {
        Button {
            withAnimation { settings.homeOrder.swapAt(index, target) }
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(.borderless)
        .disabled(!settings.homeOrder.indices.contains(target))
        .help(help)
    }
}

/// Accueil : ce qui va dans « À suivre », la météo et Sentry.
struct HomeStackSettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WeatherController.self) private var weather
    @Environment(SentryWatch.self) private var sentry
    @State private var city = ""
    @State private var searching = false
    @State private var notFound = false
    @State private var token = ""

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle(isOn: $settings.stackSummary) {
                Text("Résumé du matin et du soir")
                Text(
                    "En tête de la pile : de 5 h à 11 h ta journée (réunions, rappels, tâches, PR), de 17 h à 22 h ce qui est fait et demain."
                )
            }
            Toggle(isOn: $settings.stackMail) {
                Text("Mails")
                Text(
                    "Les mails notifiés par Missive, Mail, Spark ou Outlook, jusqu'à ce que tu ouvres l'app. Choisis dans l'app de mail ceux qui sont notifiés (VIP, importants…)."
                )
            }

            if let place = settings.weatherPlace {
                LabeledContent("Météo") {
                    HStack {
                        Text(place.label).foregroundStyle(.secondary)
                        Button("Retirer") { weather.setPlace(nil) }
                    }
                }
            } else {
                LabeledContent {
                    HStack {
                        // Dans un formulaire groupé, le titre d'un champ devient une étiquette (sans
                        // texte d'exemple) : on le cache et on montre « Ville » dans le champ.
                        TextField("Ville", text: $city, prompt: Text("Ville"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(searchCity)
                            .frame(width: 160)
                        Button("Ajouter", action: searchCity)
                            .disabled(city.trimmingCharacters(in: .whitespaces).isEmpty || searching)
                    }
                } label: {
                    Text("Météo")
                    Text(
                        notFound
                            ? String(localized: "Ville introuvable")
                            : String(localized: "Temps et pluie à venir en haut de la pile (Open-Meteo)."))
                }
            }

            if sentry.hasToken {
                LabeledContent("Sentry") {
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
                    Text("Sentry")
                    Text(
                        "Un jeton personnel avec les droits « org:read », « project:read » et « event:read ». Les nouveaux problèmes du jour et ceux en hausse vont dans la pile."
                    )
                }
                HStack {
                    SecureField("sntryu_…", text: $token)
                        .onSubmit(saveToken)
                    Button("Enregistrer", action: saveToken)
                        .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            Text("Accueil · À suivre")
        }
    }

    private func searchCity() {
        let name = city
        searching = true
        notFound = false
        Task {
            let place = await WeatherController.search(name)
            searching = false
            guard let place else {
                notFound = true
                return
            }
            city = ""
            weather.setPlace(place)
        }
    }

    private func saveToken() {
        sentry.setToken(token)
        token = ""
    }
}
