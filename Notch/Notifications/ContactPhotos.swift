import AppKit
import Contacts
import ImageIO
import OSLog
import Observation
import SQLite3
import SwiftUI

/// Qui écrit, pour illustrer un message : sa photo si on la trouve, sinon ses initiales.
struct AlertAvatar: Codable, Hashable, Sendable {
    /// Expéditeur (aussi dans un groupe).
    var name: String?
    var isGroup = false
    /// Numéro (« +33… ») ou adresse e-mail de l'expéditeur.
    var handle: String?
    /// Conversation WhatsApp (`…@lid`, `…@g.us`).
    var whatsAppID: String?
    /// Conversation de Messages (`any;+;chat…`).
    var messagesChatID: String?
    /// Photo déjà enregistrée sur le Mac (Messenger, Instagram).
    var imagePath: String?

    /// « Léa Martin » → « LM » ; `nil` sans lettres (numéro de téléphone…).
    var initials: String? {
        let letters = (name ?? "").split(whereSeparator: { $0.isWhitespace || $0 == "-" })
            .compactMap { word in word.first(where: \.isLetter) }
        guard let first = letters.first else { return nil }
        guard letters.count > 1, let last = letters.last else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }

    /// Toujours la même couleur pour la même personne (`hashValue` change à chaque lancement).
    var colorIndex: Int {
        let hash = (name ?? handle ?? "").unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1.value) }
        return Int(hash % UInt64(Self.colors.count))
    }

    static let colors: [Color] = [.blue, .purple, .pink, .orange, .teal, .indigo, .green, .red]
}

/// Photos des expéditeurs de messages, cherchées sur le Mac : photos de profil gardées par
/// WhatsApp (groupes compris), photos des groupes de Messages et Contacts (numéro ou e-mail).
/// Seul Contacts demande une autorisation ; refusée, les autres sources servent encore.
@Observable
@MainActor
final class ContactPhotos {
    static let shared = ContactPhotos()

    private var photos: [AlertAvatar: NSImage] = [:]
    @ObservationIgnored private var pending: Set<AlertAvatar> = []
    /// Recherches sans résultat : retentées au bout d'un moment (photo ajoutée, accès accordé).
    @ObservationIgnored private var missing: [AlertAvatar: Date] = [:]
    private static let retryDelay: TimeInterval = 300
    private nonisolated static let logger = Logger(subsystem: "com.guillaumeprost.notch", category: "ContactPhotos")

    /// Photo déjà trouvée ; sinon lance la recherche (la vue se met à jour quand elle arrive).
    func photo(for avatar: AlertAvatar) -> NSImage? {
        if let photo = photos[avatar] { return photo }
        if let date = missing[avatar], Date().timeIntervalSince(date) < Self.retryDelay { return nil }
        guard pending.insert(avatar).inserted else { return nil }
        Task {
            let image = await Self.find(avatar)
            pending.remove(avatar)
            if let image {
                photos[avatar] = NSImage(cgImage: image, size: .zero)
            } else {
                missing[avatar] = Date()
            }
        }
        return nil
    }

    /// Du plus précis au plus général : la conversation, puis l'expéditeur.
    private nonisolated static func find(_ avatar: AlertAvatar) async -> CGImage? {
        let local = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            if let path = avatar.imagePath, let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let image = thumbnail(data) {
                return image
            }
            if let id = avatar.whatsAppID, let image = whatsAppPhoto(id: id) { return image }
            if avatar.isGroup, let id = avatar.messagesChatID { return groupPhoto(chatID: id) }
            return nil
        }.value
        if let local { return local }
        guard let handle = avatar.handle else {
            // Expéditeur connu par son seul nom : sa fiche, si elle est la seule à ce nom.
            // Aussi dans un groupe sans photo, où WhatsApp ne donne que le nom.
            guard let name = avatar.name, avatar.initials != nil, avatar.whatsAppID == nil || avatar.isGroup else { return nil }
            return await contactPhoto(for: CNContact.predicateForContacts(matchingName: name), named: name).flatMap(thumbnail)
        }
        if let data = await contactPhoto(for: handle), let image = thumbnail(data) { return image }
        // Pas de photo dans Contacts : celle de son profil WhatsApp, si on y a son numéro.
        guard !handle.contains("@") else { return nil }
        return await Task.detached(priority: .userInitiated) {
            whatsAppPhoto(id: handle.filter { $0.isASCII && $0.isNumber } + "@s.whatsapp.net")
        }.value
    }

    // MARK: - WhatsApp

    private nonisolated static let whatsAppProfiles = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Media/Profile")

    private nonisolated static func whatsAppPhoto(id: String) -> CGImage? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: whatsAppProfiles.path)) ?? []
        // Le nom du fichier porte tantôt le numéro, tantôt l'identifiant interne (« lid »).
        guard
            let name = profileFile(for: id, in: names)
                ?? WhatsApp.aliases(of: id).lazy.compactMap({ profileFile(for: $0, in: names) }).first,
            let data = try? Data(contentsOf: whatsAppProfiles.appendingPathComponent(name))
        else { return nil }
        return thumbnail(data)
    }

    /// Fichier de la photo : `<identifiant>-<version>.jpg`, ou `.thumb` (petite). La version la
    /// plus récente d'abord, et la grande image si les deux existent.
    nonisolated static func profileFile(for id: String, in names: [String]) -> String? {
        let user = id.prefix { $0 != "@" }
        guard user.count >= 6 else { return nil }
        func version(_ name: String) -> Int {
            Int(name.dropFirst(user.count + 1).prefix { $0.isNumber }) ?? 0
        }
        // Après l'identifiant, seulement la version : un ancien groupe s'appelle « <numéro>-<date>-<version> ».
        func matches(_ name: String) -> Bool {
            guard name.hasPrefix("\(user)-"), name.hasSuffix(".jpg") || name.hasSuffix(".thumb") else { return false }
            return name.dropFirst(user.count + 1).prefix { $0 != "." }.allSatisfy(\.isNumber)
        }
        return names.filter(matches)
            .max { a, b in
                let (va, vb) = (version(a), version(b))
                return va == vb ? a.hasSuffix(".thumb") && b.hasSuffix(".jpg") : va < vb
            }
    }

    // MARK: - Messages

    /// Photo donnée à un groupe de Messages : une pièce jointe désignée par ses propriétés.
    private nonisolated static func groupPhoto(chatID: String) -> CGImage? {
        guard let properties = messagesValue("SELECT properties FROM chat WHERE guid = ?", chatID),
            let plist = try? PropertyListSerialization.propertyList(from: properties, format: nil) as? [String: Any],
            let photo = plist["groupPhotoGuid"] as? String,
            let file = messagesValue("SELECT filename FROM attachment WHERE guid = ?", photo),
            let path = String(data: file, encoding: .utf8),
            let data = try? Data(contentsOf: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        else { return nil }
        return thumbnail(data)
    }

    private nonisolated static func messagesValue(_ sql: String, _ argument: String) -> Data? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(IMessage.chatDatabaseURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, argument, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
    }

    // MARK: - Contacts

    private nonisolated static func contactPhoto(for handle: String) async -> Data? {
        await contactPhoto(for: predicate(for: handle))
    }

    private nonisolated static func predicate(for handle: String) -> sending NSPredicate {
        handle.contains("@")
            ? CNContact.predicateForContacts(matchingEmailAddress: handle)
            : CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: handle))
    }

    /// Noms complets des fiches de ce numéro ou de cet e-mail (vide sans accès à Contacts).
    nonisolated static func names(for handle: String) -> [String] {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return [] }
        let contacts = (try? CNContactStore().unifiedContacts(matching: predicate(for: handle), keysToFetch: searchKeys)) ?? []
        return contacts.compactMap { CNContactFormatter.string(from: $0, style: .fullName) }
    }

    /// Une recherche par numéro ou par e-mail échoue (« A property was not requested… ») si on ne
    /// demande pas aussi les numéros et les e-mails de la fiche.
    private nonisolated static var searchKeys: [CNKeyDescriptor] {
        [
            CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        ]
    }

    private nonisolated static var photoKeys: [CNKeyDescriptor] {
        searchKeys + [CNContactThumbnailImageDataKey as CNKeyDescriptor, CNContactImageDataKey as CNKeyDescriptor]
    }

    /// Photo de la fiche trouvée. Avec `named`, seulement si une seule fiche porte exactement ce nom.
    private nonisolated static func contactPhoto(for predicate: sending NSPredicate, named name: String? = nil) async -> Data? {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: break
        case .notDetermined:
            guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return nil }
        default: return nil
        }
        return await Task.detached(priority: .userInitiated) {
            var contacts: [CNContact]
            do {
                contacts = try CNContactStore().unifiedContacts(matching: predicate, keysToFetch: photoKeys)
            } catch {
                logger.error("Photo de contact : \(error.localizedDescription, privacy: .public)")
                return nil
            }
            if let name {
                contacts = contacts.filter { CNContactFormatter.string(from: $0, style: .fullName) == name }
                if contacts.count != 1 { return nil }
            }
            return contacts.lazy.compactMap { $0.thumbnailImageData ?? $0.imageData }.first
        }.value
    }

    /// Image réduite à la taille utile (les photos de groupe peuvent être très grandes).
    private nonisolated static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Avatar rond d'un message : photo, sinon initiales (ou silhouette) sur un fond coloré.
struct AvatarView: View {
    let avatar: AlertAvatar

    var body: some View {
        let photo = ContactPhotos.shared.photo(for: avatar)
        GeometryReader { geometry in
            ZStack {
                if let photo {
                    Image(nsImage: photo)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .transition(.opacity.combined(with: .scale(scale: 1.15)))
                } else {
                    placeholder(size: geometry.size.width)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
        }
        .animation(.smooth(duration: 0.3), value: photo != nil)
    }

    private func placeholder(size: CGFloat) -> some View {
        Rectangle()
            .fill(AlertAvatar.colors[avatar.colorIndex].gradient)
            .overlay {
                if let initials = avatar.initials {
                    Text(initials)
                        .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                } else {
                    Image(systemName: avatar.isGroup ? "person.2.fill" : "person.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
    }
}
