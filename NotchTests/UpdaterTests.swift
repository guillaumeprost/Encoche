import Foundation
import Testing

@testable import Encoche

/// Mises à jour depuis les Releases GitHub.
struct UpdaterTests {
    @Test func comparesVersions() {
        #expect(Updater.isNewer("1.3.0", than: "1.2.0"))
        #expect(Updater.isNewer("1.10.0", than: "1.9.2"))
        #expect(Updater.isNewer("2.0", than: "1.99.99"))
        #expect(!Updater.isNewer("1.2.0", than: "1.2.0"))
        #expect(!Updater.isNewer("1.2", than: "1.2.0"))
        #expect(!Updater.isNewer("1.1.9", than: "1.2.0"))
    }

    @Test func readsTheLatestRelease() throws {
        let json = Data(
            #"""
            {"tag_name": "v1.3.0", "html_url": "https://github.com/guillaumeprost/Encoche/releases/tag/v1.3.0",
             "draft": false, "prerelease": false, "body": "## Nouveautés\n\n- Gestes au trackpad\n- PR suivies",
             "assets": [
               {"name": "Encoche-1.3.0.zip",
                "browser_download_url": "https://github.com/guillaumeprost/Encoche/releases/download/v1.3.0/Encoche-1.3.0.zip"}
             ]}
            """#.utf8)
        let release = try #require(Updater.parse(json))
        #expect(release.version == "1.3.0")
        #expect(release.notes == "- Gestes au trackpad")
        let asset = try #require(release.asset)
        #expect(Updater.isTrustedDownload(asset))
    }

    @Test func ignoresPrereleasesAndForeignDownloads() throws {
        let json = Data(#"{"tag_name": "v2.0.0-beta", "html_url": "https://github.com/x", "prerelease": true}"#.utf8)
        #expect(Updater.parse(json) == nil)
        #expect(!Updater.isTrustedDownload(URL(string: "https://evil.example/Encoche-1.3.0.zip")!))
        #expect(!Updater.isTrustedDownload(URL(string: "http://github.com/guillaumeprost/Encoche/releases/download/v1/x.zip")!))
        #expect(!Updater.isTrustedDownload(URL(string: "https://github.com/someone/Encoche/releases/download/v1/x.zip")!))
    }

    @Test func signingCertificateHashIsASHA256OrNothing() {
        // Signée par un certificat (sur ton Mac) : empreinte SHA-256 en hexadécimal. Signée
        // « ad hoc » sans certificat (la CI) : aucune empreinte, donc aucune mise à jour installée.
        let hash = Updater.signingCertificateHash(of: Bundle.main.bundleURL)
        #expect(hash == nil || hash?.count == 64)
        #expect(hash?.allSatisfy(\.isHexDigit) ?? true)
    }

    @Test func folderWithoutSignatureHasNoCertificate() {
        #expect(Updater.signingCertificateHash(of: FileManager.default.temporaryDirectory) == nil)
    }
}
