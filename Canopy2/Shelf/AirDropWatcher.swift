import Foundation

/// Notices files arriving by AirDrop: watches ~/Downloads and checks each new
/// file's quarantine tag, which names the AirDrop service (sharingd) as its source.
/// Reading ~/Downloads makes macOS ask for permission once.
@MainActor
final class AirDropWatcher {
    var onArrival: ((URL) -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var seen: Set<String> = []
    /// Bumped on every on/off, so a slow start that finishes late is dropped.
    private var generation = 0
    private let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads", isDirectory: true)

    func setEnabled(_ enabled: Bool) {
        source?.cancel()
        source = nil
        generation += 1
        guard enabled else { return }
        let expected = generation
        let folder = self.folder
        // The first read of ~/Downloads waits for the user to answer macOS's
        // permission prompt: never on the main thread, or the app freezes.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let names = Set(Self.files(in: folder).map(\.lastPathComponent))
            let descriptor = open(folder.path(percentEncoded: false), O_EVTONLY)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == expected, descriptor >= 0 else {
                        if descriptor >= 0 { close(descriptor) }
                        return
                    }
                    self.start(watching: descriptor, seen: names)
                }
            }
        }
    }

    private func start(watching descriptor: Int32, seen names: Set<String>) {
        seen = names
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.folderChanged() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    nonisolated private static func files(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
    }

    private func folderChanged() {
        // AirDrop may still be writing; look once it has settled.
        let folder = self.folder
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            let urls = await Task.detached(priority: .utility) { Self.files(in: folder) }.value
            self?.scan(urls)
        }
    }

    private func scan(_ urls: [URL]) {
        for url in urls where !seen.contains(url.lastPathComponent) {
            seen.insert(url.lastPathComponent)
            let name = url.lastPathComponent
            guard !name.hasSuffix(".download"), !name.hasSuffix(".crdownload"), !name.hasSuffix(".part") else { continue }
            if Self.isFromAirDrop(url) {
                onArrival?(url)
            }
        }
    }

    nonisolated static func isFromAirDrop(_ url: URL) -> Bool {
        let path = url.path(percentEncoded: false)
        let length = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0)
        guard length > 0 else { return false }
        var buffer = [UInt8](repeating: 0, count: length)
        guard getxattr(path, "com.apple.quarantine", &buffer, length, 0, 0) > 0 else { return false }
        let tag = String(decoding: buffer, as: UTF8.self)
        return tag.localizedCaseInsensitiveContains("sharingd") || tag.localizedCaseInsensitiveContains("airdrop")
    }
}
