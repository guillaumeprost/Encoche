import AppKit
import Contacts
import Observation

/// Photos des contacts, retrouvées par numéro de téléphone ou adresse e-mail dans Contacts
/// (messages WhatsApp et Messages). La première demande déclenche l'autorisation de macOS ; refusée, l'icône de
/// l'app reste affichée.
@Observable
@MainActor
final class ContactPhotos {
    static let shared = ContactPhotos()

    /// Photo par numéro ; `nil` enregistré : contact sans photo (on ne recherche plus).
    private var photos: [String: NSImage?] = [:]
    @ObservationIgnored private var pending: Set<String> = []

    /// Photo déjà trouvée ; sinon lance la recherche (la vue se met à jour quand elle arrive).
    func photo(for phone: String) -> NSImage? {
        let key = Self.key(phone)
        if let cached = photos[key] { return cached }
        load(key: key, phone: phone)
        return nil
    }

    private func load(key: String, phone: String) {
        guard !pending.contains(key) else { return }
        pending.insert(key)
        Task {
            let data = await Self.thumbnail(for: phone)
            pending.remove(key)
            photos[key] = data.flatMap(NSImage.init(data:))
        }
    }

    /// Numéro réduit à ses chiffres : « +33 6 12… » et « +33612… » sont le même contact ;
    /// adresse e-mail en minuscules.
    nonisolated static func key(_ phone: String) -> String {
        if phone.contains("@") { return phone.lowercased() }
        return phone.filter { $0.isASCII && $0.isNumber }
    }

    private nonisolated static func thumbnail(for phone: String) async -> Data? {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: break
        case .notDetermined:
            guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return nil }
        default: return nil
        }
        return await Task.detached(priority: .utility) {
            let store = CNContactStore()
            let predicate =
                phone.contains("@")
                ? CNContact.predicateForContacts(matchingEmailAddress: phone)
                : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: phone))
            let keys = [CNContactThumbnailImageDataKey as CNKeyDescriptor]
            let contacts = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
            return contacts.lazy.compactMap(\.thumbnailImageData).first
        }.value
    }
}
