import Foundation

enum SongArtworkStore {
    static var directory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("SongArtwork", isDirectory: true)
    }

    static func url(for name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    static func write(_ data: Data, name: String) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = url(for: name)
        if fm.fileExists(atPath: target.path) { return true }
        return (try? data.write(to: target, options: .atomic)) != nil
    }

    static func prune(keeping names: Set<String>) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? [] where !names.contains(name) {
            try? fm.removeItem(at: url(for: name))
        }
    }
}

extension SongMetadata {
    var fullArtworkData: Data? {
        if let artworkData { return artworkData }
        guard let artworkFileName else { return nil }
        return try? Data(contentsOf: SongArtworkStore.url(for: artworkFileName))
    }

    mutating func offloadArtwork() {
        guard let data = artworkData else { return }
        let name = artworkFileName ?? "\(UUID().uuidString).art"
        if SongArtworkStore.write(data, name: name) {
            artworkFileName = name
            artworkData = nil
        }
    }

    mutating func hydrateArtworkFromDisk() {
        guard artworkData == nil, artworkFileName != nil else { return }
        artworkData = fullArtworkData
    }
}
