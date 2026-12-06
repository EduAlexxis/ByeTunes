import Foundation

enum AppCacheManager {
    private static var roots: [URL] {
        let fm = FileManager.default
        var urls = [fm.temporaryDirectory]
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            urls.append(caches)
        }
        return urls
    }

    @MainActor
    private static func protectedPaths() -> Set<String> {
        var paths = QueuePersistenceStore.referencedLocalPaths()
        DownloadViewModel.shared.emittedSongs.forEach { paths.insert($0.localURL.path) }
        return Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    @MainActor
    static var isBusy: Bool {
        let vm = DownloadViewModel.shared
        return !vm.activeDownloadTrackIDs.isEmpty || !vm.pendingQueue.isEmpty
    }

    @MainActor
    static func measure() async -> Int64 {
        let protected = protectedPaths()
        let roots = roots
        return await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for file in files(in: roots) where !protected.contains(file.url.standardizedFileURL.path) {
                total += file.size
            }
            return total
        }.value
    }

    @MainActor
    static func clear() async -> Int64 {
        let protected = protectedPaths()
        let roots = roots
        return await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var freed: Int64 = 0
            for file in files(in: roots) where !protected.contains(file.url.standardizedFileURL.path) {
                if (try? fm.removeItem(at: file.url)) != nil {
                    freed += file.size
                }
            }
            for root in roots {
                pruneEmptyDirectories(in: root)
            }
            return freed
        }.value
    }

    struct Breakdown {
        var cache: Int64 = 0
        var queued: Int64 = 0
        var artwork: Int64 = 0
        var kept: Int64 = 0
        var backups: Int64 = 0
        var other: Int64 = 0

        nonisolated init() {}

        var total: Int64 { cache + queued + artwork + kept + backups + other }
    }

    @MainActor
    static func backupFolders() -> [URL] {
        let names = [".db_snapshots", "db_snapshots", "Backups", "PlaylistBackups", "MusicContainerExport"]
        var bases = [URL.documentsDirectory]
        if let shared = DeviceManager.sharedContainerURL {
            bases.append(shared)
        }
        return bases.flatMap { base in names.map { base.appendingPathComponent($0, isDirectory: true) } }
    }

    @MainActor
    static func breakdown() async -> Breakdown {
        let protected = protectedPaths()
        let roots = roots
        let keptURL = SongMetadata.persistentDownloadsDirectory()
        let artworkURL = SongArtworkStore.directory
        let backupURLs = backupFolders()
        let documentsURL = URL.documentsDirectory
        let supportURL = URL.applicationSupportDirectory
        let scoped = keptURL.startAccessingSecurityScopedResource()
        defer { if scoped { keptURL.stopAccessingSecurityScopedResource() } }
        return await Task.detached(priority: .utility) {
            var result = Breakdown()
            for file in files(in: roots) {
                if protected.contains(file.url.standardizedFileURL.path) {
                    result.queued += file.size
                } else {
                    result.cache += file.size
                }
            }
            result.artwork = directorySize(artworkURL)
            result.kept = directorySize(keptURL)
            let documents = directorySize(documentsURL)
            let support = directorySize(supportURL)
            let keptInsideDocuments = keptURL.standardizedFileURL.path.hasPrefix(documentsURL.standardizedFileURL.path)
            var counted: Int64 = 0
            let documentsPath = documentsURL.standardizedFileURL.path
            for folder in backupURLs {
                let size = directorySize(folder)
                result.backups += size
                if folder.standardizedFileURL.path.hasPrefix(documentsPath) {
                    counted += size
                }
            }
            counted += result.artwork + (keptInsideDocuments ? result.kept : 0)
            result.other = max(documents + support - counted, 0)
            return result
        }.value
    }

    @MainActor
    static func clearQueuedSongs() async -> Int64 {
        let protected = protectedPaths()
        let artworkURL = SongArtworkStore.directory
        let freed = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var freed: Int64 = directorySize(artworkURL)
            for path in protected {
                let url = URL(fileURLWithPath: path)
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                if (try? fm.removeItem(at: url)) != nil { freed += size }
            }
            try? fm.removeItem(at: artworkURL)
            return freed
        }.value
        QueuePersistenceStore.clearMusicQueue()
        let vm = DownloadViewModel.shared
        vm.emittedSongs.removeAll()
        vm.deliveredEmittedCount = 0
        NotificationCenter.default.post(name: NSNotification.Name("ClearSongQueue"), object: nil)
        return freed
    }

    @MainActor
    static func clearQueueArtwork() async -> Int64 {
        let artworkURL = SongArtworkStore.directory
        return await Task.detached(priority: .utility) {
            let freed = directorySize(artworkURL)
            try? FileManager.default.removeItem(at: artworkURL)
            return freed
        }.value
    }

    @MainActor
    static func clearBackups() async -> Int64 {
        let folders = backupFolders()
        return await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var freed: Int64 = 0
            for folder in folders {
                let size = directorySize(folder)
                for child in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                    try? fm.removeItem(at: child)
                }
                freed += max(size - directorySize(folder), 0)
            }
            return freed
        }.value
    }

    @MainActor
    static func clearKeptDownloads() async -> Int64 {
        let keptURL = SongMetadata.persistentDownloadsDirectory()
        let scoped = keptURL.startAccessingSecurityScopedResource()
        defer { if scoped { keptURL.stopAccessingSecurityScopedResource() } }
        return await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let before = directorySize(keptURL)
            for child in (try? fm.contentsOfDirectory(at: keptURL, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.removeItem(at: child)
            }
            return max(before - directorySize(keptURL), 0)
        }.value
    }

    nonisolated static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }

    nonisolated private static func files(in roots: [URL]) -> [(url: URL, size: Int64)] {
        let fm = FileManager.default
        var result: [(url: URL, size: Int64)] = []
        for root in roots {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { continue }
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true else { continue }
                result.append((url, Int64(values.fileSize ?? 0)))
            }
        }
        return result
    }

    nonisolated private static func pruneEmptyDirectories(in root: URL) {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for child in children {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            pruneEmptyDirectories(in: child)
            if let remaining = try? fm.contentsOfDirectory(atPath: child.path), remaining.isEmpty {
                try? fm.removeItem(at: child)
            }
        }
    }

    static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
