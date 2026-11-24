import AppKit
import Observation

/// Favicons des sites (Meet, YouTube…), téléchargés une fois puis gardés sur le disque.
/// Demandés directement au site, sans passer par un service tiers.
@Observable
@MainActor
final class Favicons {
    static let shared = Favicons()

    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var failed: Set<String> = []

    private static let folder: URL = {
        let url = URL.appSupport.appendingPathComponent("Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Favicon du site, ou `nil` tant qu'il n'est pas arrivé (la vue se met à jour ensuite).
    func image(for host: String) -> NSImage? {
        if let image = images[host] { return image }
        if let data = try? Data(contentsOf: Self.file(for: host)), let image = NSImage(data: data) {
            images[host] = image
            return image
        }
        load(host)
        return nil
    }

    /// Nom du site à afficher : « youtube.com » pour « www.youtube.com ».
    nonisolated static func displayName(of host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func file(for host: String) -> URL {
        folder.appendingPathComponent(host.replacingOccurrences(of: "/", with: "_") + ".png")
    }

    private func load(_ host: String) {
        guard !loading.contains(host), !failed.contains(host) else { return }
        loading.insert(host)
        Task {
            defer { loading.remove(host) }
            guard let data = await Self.download(host), let image = NSImage(data: data) else {
                failed.insert(host)
                return
            }
            try? data.write(to: Self.file(for: host), options: .atomic)
            images[host] = image
        }
    }

    /// `/favicon.ico`, sinon l'icône déclarée dans la page d'accueil (`<link rel="icon">`).
    private nonisolated static func download(_ host: String) async -> Data? {
        guard let origin = URL(string: "https://\(host)/") else { return nil }
        if let data = await fetchImage(origin.appendingPathComponent("favicon.ico")) { return data }
        guard let (page, _) = try? await URLSession.shared.data(from: origin),
            let href = iconHref(in: String(decoding: page.prefix(200_000), as: UTF8.self)),
            let url = URL(string: href, relativeTo: origin)
        else { return nil }
        return await fetchImage(url.absoluteURL)
    }

    private nonisolated static func fetchImage(_ url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200, NSImage(data: data) != nil
        else { return nil }
        return data
    }

    /// Lien de la première icône déclarée dans le HTML.
    nonisolated static func iconHref(in html: String) -> String? {
        let tags = html.matches(of: /<link\b[^>]*>/.ignoresCase())
        for tag in tags {
            let text = String(tag.output)
            guard let rel = attribute("rel", in: text)?.lowercased(),
                rel.split(separator: " ").contains(where: { $0 == "icon" || $0 == "apple-touch-icon" }),
                let href = attribute("href", in: text)
            else { continue }
            return href.replacingOccurrences(of: "&amp;", with: "&")
        }
        return nil
    }

    private nonisolated static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = try? Regex("\(name)\\s*=\\s*[\"']([^\"']*)[\"']").ignoresCase()
        guard let pattern, let match = tag.firstMatch(of: pattern) else { return nil }
        return match.output[1].substring.map(String.init)
    }
}
