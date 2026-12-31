import AppKit
import Observation

/// Lieu de la météo, choisi dans les réglages (pas de localisation : rien ne quitte le Mac que le nom cherché).
struct WeatherPlace: Codable, Equatable {
    let name: String
    let country: String?
    let latitude: Double
    let longitude: Double

    var label: String { [name, country].compactMap { $0 }.joined(separator: ", ") }
}

/// Le temps qu'il fait, et la pluie qui arrive dans les 3 prochaines heures.
struct WeatherNow: Equatable {
    enum Rain: Equatable {
        case now
        case at(Date)
    }

    let temperature: Double
    let code: Int
    let isDay: Bool
    var high: Double?
    var low: Double?
    var rain: Rain?
}

/// Météo d'Open-Meteo (gratuit, sans compte), relue tous les quarts d'heure.
@Observable
@MainActor
final class WeatherController {
    private static let interval: TimeInterval = 15 * 60
    /// En dessous (mm par quart d'heure), ce n'est pas de la pluie.
    nonisolated static let rainThreshold = 0.1

    private(set) var current: WeatherNow?
    private let settings: AppSettings
    @ObservationIgnored private var periodicRefresh: PeriodicRefresh?
    @ObservationIgnored private var lastLoad: Date?

    init(settings: AppSettings) {
        self.settings = settings
        periodicRefresh = PeriodicRefresh(every: Self.interval) { [weak self] in self?.refresh() }
        refresh()
    }

    func setPlace(_ place: WeatherPlace?) {
        settings.weatherPlace = place
        current = nil
        refresh()
    }

    /// Relit la météo si le dernier relevé date (l'encoche qui s'ouvre, par exemple).
    func refreshIfStale() {
        guard let lastLoad, Date().timeIntervalSince(lastLoad) < Self.interval else { return refresh() }
    }

    func refresh() {
        guard let place = settings.weatherPlace else { return }
        Task { [weak self] in
            guard let weather = await Self.load(place) else { return }
            guard let self, self.settings.weatherPlace == place else { return }
            self.lastLoad = Date()
            if self.current != weather { self.current = weather }
        }
    }

    func openWeatherApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Weather.app"))
    }

    // MARK: - Open-Meteo

    private nonisolated static func load(_ place: WeatherPlace) async -> WeatherNow? {
        guard var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast") else { return nil }
        components.queryItems = [
            .init(name: "latitude", value: String(place.latitude)),
            .init(name: "longitude", value: String(place.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day,precipitation"),
            .init(name: "minutely_15", value: "precipitation"),
            .init(name: "forecast_minutely_15", value: "12"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
        ]
        guard let url = components.url,
            let (data, response) = try? await URLSession.shared.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return parse(data, now: Date())
    }

    private struct Forecast: Decodable {
        struct Current: Decodable {
            let temperature: Double
            let code: Int
            let isDay: Int?
            let precipitation: Double?

            enum CodingKeys: String, CodingKey {
                case temperature = "temperature_2m"
                case code = "weather_code"
                case isDay = "is_day"
                case precipitation
            }
        }
        struct Minutely: Decodable {
            let time: [Double]
            let precipitation: [Double?]
        }
        struct Daily: Decodable {
            let high: [Double?]
            let low: [Double?]

            enum CodingKeys: String, CodingKey {
                case high = "temperature_2m_max"
                case low = "temperature_2m_min"
            }
        }
        let current: Current
        let minutely: Minutely?
        let daily: Daily?

        enum CodingKeys: String, CodingKey {
            case current, daily
            case minutely = "minutely_15"
        }
    }

    nonisolated static func parse(_ data: Data, now: Date) -> WeatherNow? {
        guard let forecast = try? JSONDecoder().decode(Forecast.self, from: data) else { return nil }
        var weather = WeatherNow(
            temperature: forecast.current.temperature, code: forecast.current.code,
            isDay: forecast.current.isDay != 0,
            high: forecast.daily?.high.first ?? nil,
            low: forecast.daily?.low.first ?? nil)
        if (forecast.current.precipitation ?? 0) >= rainThreshold {
            weather.rain = .now
        } else if let minutely = forecast.minutely {
            for (time, amount) in zip(minutely.time, minutely.precipitation) {
                let date = Date(timeIntervalSince1970: time)
                guard date > now, let amount, amount >= rainThreshold else { continue }
                weather.rain = .at(date)
                break
            }
        }
        return weather
    }

    /// Cherche une ville par son nom (géocodage d'Open-Meteo).
    nonisolated static func search(_ name: String) async -> WeatherPlace? {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        else { return nil }
        let language = Locale.current.language.languageCode?.identifier ?? "fr"
        components.queryItems = [
            .init(name: "name", value: query), .init(name: "count", value: "1"),
            .init(name: "language", value: language), .init(name: "format", value: "json"),
        ]
        guard let url = components.url, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return parsePlace(data)
    }

    private struct Places: Decodable {
        struct Result: Decodable {
            let name: String
            let country: String?
            let latitude: Double
            let longitude: Double
        }
        let results: [Result]?
    }

    nonisolated static func parsePlace(_ data: Data) -> WeatherPlace? {
        guard let first = (try? JSONDecoder().decode(Places.self, from: data))?.results?.first else { return nil }
        return WeatherPlace(name: first.name, country: first.country, latitude: first.latitude, longitude: first.longitude)
    }

    /// Symbole SF d'un code météo WMO.
    nonisolated static func symbol(code: Int, isDay: Bool) -> String {
        switch code {
        case 0: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51, 53, 55, 56, 57: "cloud.drizzle.fill"
        case 61, 63, 66, 80, 81: "cloud.rain.fill"
        case 65, 67, 82: "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: "cloud.snow.fill"
        case 95, 96, 99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    /// Le temps en quelques mots, pour l'infobulle.
    nonisolated static func description(code: Int) -> String {
        switch code {
        case 0: String(localized: "Ciel dégagé")
        case 1, 2: String(localized: "Éclaircies")
        case 3: String(localized: "Couvert")
        case 45, 48: String(localized: "Brouillard")
        case 51, 53, 55, 56, 57: String(localized: "Bruine")
        case 61, 63, 66, 80, 81: String(localized: "Pluie")
        case 65, 67, 82: String(localized: "Forte pluie")
        case 71, 73, 75, 77, 85, 86: String(localized: "Neige")
        case 95, 96, 99: String(localized: "Orage")
        default: String(localized: "Nuageux")
        }
    }
}
