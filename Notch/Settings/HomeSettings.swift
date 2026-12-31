import SwiftUI

/// Accueil : ses colonnes, et ce que montre « À suivre ».
struct HomeSettings: View {
    var body: some View {
        HomeColumnsSettingsSection()
        HomeStackSettingsSection()
    }
}

/// Accueil : l'ordre des colonnes, et quand les montrer.
private struct HomeColumnsSettingsSection: View {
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
            Text("Colonnes")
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

/// Accueil : ce qui va dans « À suivre », et la météo.
private struct HomeStackSettingsSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(WeatherController.self) private var weather
    @State private var city = ""
    @State private var searching = false
    @State private var notFound = false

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
                        TextField("Ville", text: $city, prompt: Text("Ville"))
                            .fieldInRow()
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
        } header: {
            Text("À suivre")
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
}
