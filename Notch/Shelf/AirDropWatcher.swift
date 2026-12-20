import AppKit
import Foundation

/// Fichiers reçus par AirDrop : ils arrivent dans Téléchargements avec la quarantaine de
/// `sharingd`. On les pose sur l'Étagère et on l'annonce dans l'encoche.
///
/// L'avancement du transfert est déjà affiché par `DownloadMonitor` quand macOS le publie ;
/// ici on attend que le dossier se calme pour annoncer tout le lot d'un coup.
@MainActor
final class AirDropWatcher {
    var shelf: ShelfController?
    var alerts: AlertCenter?
    var isEnabled: () -> Bool = { true }

    private let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    private var source: DispatchSourceFileSystemObject?
    /// Noms déjà vus dans Téléchargements (au lancement, puis à chaque lecture).
    private var known: Set<String> = []
    /// Fichiers AirDrop arrivés depuis la dernière annonce.
    private var pending: [URL] = []
    private var scanTask: Task<Void, Never>?

    func start() {
        guard source == nil, let folder else { return }
        known = Set(Self.names(in: folder))
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.folderChanged() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    /// Un lot de photos arrive fichier par fichier : on attend 2 s de calme avant d'annoncer.
    private func folderChanged() {
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.scan()
        }
    }

    private func scan() {
        guard let folder else { return }
        let names = Self.names(in: folder)
        let added = names.filter { !known.contains($0) && !Self.isPartial($0) }
        known.formUnion(names.filter { !Self.isPartial($0) })
        pending += added.map { folder.appendingPathComponent($0) }.filter(Self.isFromAirDrop)
        guard !pending.isEmpty else { return }
        let received = pending
        pending = []
        guard isEnabled() else { return }
        shelf?.add(received)
        alerts?.post(
            NotchAlert(
                icon: .symbol("dot.radiowaves.up.forward", .blue),
                source: "AirDrop",
                title: Self.title(for: received),
                body: String(localized: "Sur l'Étagère"),
                action: .run { NSWorkspace.shared.activateFileViewerSelecting(received) }
            ))
    }

    /// « IMG_3670.HEIC reçu », « 3 photos reçues », « 4 fichiers reçus ».
    nonisolated static func title(for urls: [URL]) -> String {
        if urls.count == 1 { return String(localized: "\(urls[0].lastPathComponent) reçu") }
        let images = ["heic", "jpg", "jpeg", "png", "dng", "gif", "tiff"]
        let allImages = urls.allSatisfy { images.contains($0.pathExtension.lowercased()) }
        return allImages ? String(localized: "\(urls.count) photos reçues") : String(localized: "\(urls.count) fichiers reçus")
    }

    private static func names(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// Fichiers encore en cours d'écriture (navigateurs) ou cachés.
    nonisolated static func isPartial(_ name: String) -> Bool {
        name.hasPrefix(".") || [".download", ".crdownload", ".part"].contains { name.hasSuffix($0) }
    }

    /// Quarantaine « 0081;6ae765cf;sharingd;… » : posée par le service de partage (AirDrop).
    nonisolated static func isFromAirDrop(_ url: URL) -> Bool {
        let size = getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0)
        guard size > 0 else { return false }
        var buffer = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, "com.apple.quarantine", &buffer, size, 0, 0) == size else { return false }
        return quarantineAgent(String(decoding: buffer, as: UTF8.self)) == "sharingd"
    }

    nonisolated static func quarantineAgent(_ value: String) -> String? {
        let fields = value.split(separator: ";", omittingEmptySubsequences: false)
        return fields.count > 2 ? String(fields[2]) : nil
    }
}
