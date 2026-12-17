import Foundation
import Testing

@testable import Encoche

/// Avatar d'un message : initiales, couleur et photo de profil WhatsApp.
struct AlertAvatarTests {
    @Test func initials() {
        #expect(AlertAvatar(name: "Léa Martin").initials == "LM")
        #expect(AlertAvatar(name: "Jean-Paul de la Tour").initials == "JT")
        #expect(AlertAvatar(name: "élodie").initials == "É")
        #expect(AlertAvatar(name: "🎉 Zoé").initials == "Z")
        #expect(AlertAvatar(name: "+33 6 12 34 56 78").initials == nil)
        #expect(AlertAvatar(name: nil).initials == nil)
    }

    @Test func colorIsStableAndValid() {
        for name in ["Léa", "Paul", "Famille", ""] {
            let index = AlertAvatar(name: name).colorIndex
            #expect(AlertAvatar.colors.indices.contains(index))
            #expect(index == AlertAvatar(name: name, handle: "+33612345678").colorIndex)
        }
    }

    @Test func picksTheLatestWhatsAppPhotoOfTheRightChat() {
        let names = [
            "33612345678-100.jpg", "33612345678-200.thumb", "33612345678-200.jpg", "336123456789-900.jpg",
            "120363000000000001-50.thumb", "autre.txt",
        ]
        #expect(ContactPhotos.profileFile(for: "33612345678@s.whatsapp.net", in: names) == "33612345678-200.jpg")
        #expect(ContactPhotos.profileFile(for: "120363000000000001@g.us", in: names) == "120363000000000001-50.thumb")
        #expect(ContactPhotos.profileFile(for: "33600000000", in: names) == nil)
        #expect(ContactPhotos.profileFile(for: "", in: names) == nil)
    }
}
