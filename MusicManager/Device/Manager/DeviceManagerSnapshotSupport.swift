import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Snapshot Support
extension DeviceManager {
    func restoreSnapshotDirectory(_ snapshotDir: URL, progress: SnapshotProgressHandler? = nil, completion: @escaping (Bool, String) -> Void) {
        progress?("Preparing restore...", nil)
        let fm = FileManager.default
        let dbLocal = snapshotDir.appendingPathComponent("MediaLibrary.sqlitedb")

        if let fullBackupRoot = existingFullBackupRoot(in: snapshotDir) {
            restoreFullITunesBackupCopy(fullBackupRoot, progress: progress, completion: completion)
            return
        }

        guard fm.fileExists(atPath: dbLocal.path) else {
            completion(false, "Snapshot missing MediaLibrary.sqlitedb")
            return
        }
        
        guard self.killMusicBeforeOperation() else {
            completion(false, "Cancelled: Music was not confirmed killed.")
            return
        }

        let finalDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb"
        let tempDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb.temp"
        let shmPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm"
        let walPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal"
        let ringtonePath = "/iTunes_Control/Ringtones/Ringtones.plist"

        progress?("Uploading database...", 0.25)
        let hd = Hotd0gFileAccess()
        try? hd.createDirectory(at: "/iTunes_Control/iTunes")
        try? hd.createDirectory(at: "/iTunes_Control/Ringtones")

        let semUploadDB = DispatchSemaphore(value: 0)
        var dbUploadOK = false
        self.uploadFileToDevice(localURL: dbLocal, remotePath: tempDBPath) { ok in
            dbUploadOK = ok
            semUploadDB.signal()
        }
        semUploadDB.waitForTransfer()

        guard dbUploadOK else {
            completion(false, "Failed uploading snapshot DB")
            return
        }

        progress?("Swapping database...", 0.55)
        guard self.replaceRemoteMediaLibrary(
            tempDBPath: tempDBPath,
            finalDBPath: finalDBPath,
            shmPath: shmPath,
            walPath: walPath,
            logContext: "[Backup]"
        ) else {
            Logger.shared.log("[Backup] Rename failed while restoring DB")
            completion(false, "Failed swapping restored DB")
            return
        }

        let ringtoneLocal = snapshotDir.appendingPathComponent("Ringtones.plist")
        if fm.fileExists(atPath: ringtoneLocal.path) {
            progress?("Restoring ringtones...", 0.65)
            let semRingtone = DispatchSemaphore(value: 0)
            self.uploadFileToDevice(localURL: ringtoneLocal, remotePath: ringtonePath) { _ in
                semRingtone.signal()
            }
            semRingtone.waitForTransfer()
        }

        let artworkRoot = snapshotDir.appendingPathComponent(snapshotArtworkDirectory, isDirectory: true)
        var restoredArtwork = 0
        if fm.fileExists(atPath: artworkRoot.path) {
            let hd = Hotd0gFileAccess()
            try? hd.createDirectory(at: "/iTunes_Control/iTunes/Artwork")
            try? hd.createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals")

            let originalsAbsolute = resolveITunesControlPath("/iTunes_Control/iTunes/Artwork/Originals")
            let topLevel = (try? fm.contentsOfDirectory(atPath: artworkRoot.path)) ?? []
            for (index, name) in topLevel.enumerated() {
                progress?("Restoring artwork \(index + 1)/\(topLevel.count)...", 0.65 + Double(index) / Double(max(topLevel.count, 1)) * 0.3)
                let source = artworkRoot.appendingPathComponent(name)
                let destination = "\(originalsAbsolute)/\(name)"
                if !fm.fileExists(atPath: destination) {
                    if (try? fm.copyItem(atPath: source.path, toPath: destination)) != nil {
                        restoredArtwork += countFilesInTree(source)
                        Hotd0gService.shared.repairPermissionsRecursively(at: destination)
                        continue
                    }
                }
                try? hd.createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals/\(name)")
                guard let files = fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
                for case let fileURL as URL in files {
                    guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                    let relative = fileURL.path.replacingOccurrences(of: source.path + "/", with: "")
                    let target = "\(destination)/\(relative)"
                    if fm.fileExists(atPath: target) { continue }
                    try? fm.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    if (try? fm.copyItem(atPath: fileURL.path, toPath: target)) != nil {
                        restoredArtwork += 1
                    }
                }
                Hotd0gService.shared.repairPermissionsRecursively(at: destination)
            }
        }
        Logger.shared.log("[Backup] Restored artwork files: \(restoredArtwork)")
        
        progress?("Restore complete.", 1)
        self.sendSyncFinishedNotification()
        Logger.shared.log("[Backup] Restore complete from \(snapshotDir.lastPathComponent)")
        completion(true, "Restored: \(snapshotDir.lastPathComponent)")
    }

    func countFilesInTree(_ url: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        var count = 0
        for case let item as URL in enumerator where (try? item.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            count += 1
        }
        return count
    }

    func createFullITunesBackupCopy(in snapshotDir: URL, progress: SnapshotProgressHandler? = nil) -> (success: Bool, message: String) {
        let fm = FileManager.default
        let backupRoot = snapshotDir.appendingPathComponent(snapshotFullBackupDirectory, isDirectory: true)

        try? fm.removeItem(at: backupRoot)

        do {
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        } catch {
            return (false, "Failed creating full backup folder")
        }

        let roots = [
            "/iTunes_Control/iTunes",
            "/iTunes_Control/Music",
            "/iTunes_Control/Ringtones"
        ]

        let hd = Hotd0gFileAccess()
        var topLevel: [String] = []
        for remoteRoot in roots {
            guard hd.status(at: remoteRoot).exists, let names = try? hd.listDirectory(at: remoteRoot) else { continue }
            topLevel.append(contentsOf: names.map { "\(remoteRoot)/\($0)" })
        }
        guard !topLevel.isEmpty else {
            try? fm.removeItem(at: backupRoot)
            return (false, "No files found for full backup")
        }

        for (index, remotePath) in topLevel.enumerated() {
            progress?("Copying full backup \(index + 1)/\(topLevel.count)...", 0.48 + (Double(index + 1) / Double(topLevel.count) * 0.48))
            let relative = remotePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let localURL = backupRoot.appendingPathComponent(relative)
            try? fm.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try fm.copyItem(atPath: resolveITunesControlPath(remotePath), toPath: localURL.path)
            } catch {
                Logger.shared.log("[Backup] Bulk copy of \(remotePath) failed (\(error.localizedDescription)), copying file by file")
                try? fm.removeItem(at: localURL)
                for file in listRemoteFilesForBackupHotd0g(remotePath: remotePath) {
                    let fileRelative = file.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    _ = copyRemoteFileToLocalHotd0g(remotePath: file, localURL: backupRoot.appendingPathComponent(fileRelative))
                }
            }
        }

        var copied = 0
        if let enumerator = fm.enumerator(at: backupRoot, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in enumerator where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                copied += 1
            }
        }

        guard copied > 0 else {
            try? fm.removeItem(at: backupRoot)
            return (false, "No files found for full backup")
        }

        progress?("Full backup copy saved.", 0.98)
        let size = directorySize(backupRoot)
        return (true, "Full backup saved (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))")
    }

    func restoreFullITunesBackupCopy(_ backupRoot: URL, progress: SnapshotProgressHandler? = nil, completion: @escaping (Bool, String) -> Void) {
        Logger.shared.log("[Backup] Restoring full backup copy...")
        progress?("Preparing full backup restore...", 0.12)

        guard self.killMusicBeforeOperation() else {
            completion(false, "Cancelled: Music was not confirmed killed.")
            return
        }

        let fm = FileManager.default
        let hd = Hotd0gFileAccess()
        let localITunesControl = backupRoot.appendingPathComponent("iTunes_Control", isDirectory: true)
        let rootNames = ["iTunes", "Music", "Ringtones"]
        let stagingPath = "/iTunes_Control/.restore-staging"
        let stagingAbsolute = resolveITunesControlPath(stagingPath)

        func countFiles(_ url: URL) -> Int {
            guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
            var count = 0
            for case let item as URL in enumerator where (try? item.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                count += 1
            }
            return count
        }

        func discard(_ remotePath: String) {
            let absolute = resolveITunesControlPath(remotePath)
            guard fm.fileExists(atPath: absolute) else { return }
            if (try? fm.removeItem(atPath: absolute)) == nil {
                try? removeItemRecursivelyHotd0g(remotePath)
            }
        }

        let presentRoots = rootNames.filter { fm.fileExists(atPath: localITunesControl.appendingPathComponent($0).path) }
        guard !presentRoots.isEmpty else {
            completion(false, "Backup contains no iTunes_Control folders. Nothing was changed.")
            return
        }

        progress?("Checking free space...", 0.16)
        let required = Int64(directorySize(backupRoot))
        let mediaURL = URL(fileURLWithPath: Hotd0gService.mediaRoot)
        if let available = (try? mediaURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage,
           available < required + 200_000_000 {
            let needed = ByteCountFormatter.string(fromByteCount: required + 200_000_000, countStyle: .file)
            completion(false, "Not enough free space to restore safely. About \(needed) needed. Nothing was changed.")
            return
        }

        progress?("Copying backup to staging...", 0.22)
        discard(stagingPath)
        try? hd.createDirectory(at: stagingPath)

        for (index, name) in presentRoots.enumerated() {
            progress?("Copying \(name)...", 0.22 + Double(index) / Double(presentRoots.count) * 0.4)
            do {
                try fm.copyItem(atPath: localITunesControl.appendingPathComponent(name).path, toPath: "\(stagingAbsolute)/\(name)")
            } catch {
                Logger.shared.log("[Backup] Staging copy of \(name) failed: \(error.localizedDescription)")
                discard(stagingPath)
                completion(false, "Could not copy the backup to the device. Nothing was changed.")
                return
            }
        }

        progress?("Verifying copy...", 0.66)
        let expectedFiles = presentRoots.reduce(0) { $0 + countFiles(localITunesControl.appendingPathComponent($1)) }
        let stagedFiles = countFiles(URL(fileURLWithPath: stagingAbsolute))
        guard stagedFiles == expectedFiles, expectedFiles > 0 else {
            Logger.shared.log("[Backup] Staging verification failed: expected \(expectedFiles), staged \(stagedFiles)")
            discard(stagingPath)
            completion(false, "The copy on the device did not match the backup. Nothing was changed.")
            return
        }

        progress?("Fixing permissions...", 0.72)
        Hotd0gService.shared.repairPermissionsRecursively(at: stagingAbsolute)

        progress?("Swapping in restored folders...", 0.82)
        var swapped: [String] = []

        func rollback() {
            for name in swapped.reversed() {
                let live = "/iTunes_Control/\(name)"
                let old = "/iTunes_Control/.restore-old-\(name)"
                discard(live)
                if fm.fileExists(atPath: resolveITunesControlPath(old)) {
                    try? hd.moveItem(from: old, to: live)
                }
            }
            discard(stagingPath)
        }

        for name in rootNames {
            let live = "/iTunes_Control/\(name)"
            let old = "/iTunes_Control/.restore-old-\(name)"
            let staged = "\(stagingPath)/\(name)"
            discard(old)
            let hadLive = fm.fileExists(atPath: resolveITunesControlPath(live))
            let hasStaged = fm.fileExists(atPath: resolveITunesControlPath(staged))
            if hadLive {
                do {
                    try hd.moveItem(from: live, to: old)
                } catch {
                    Logger.shared.log("[Backup] Could not move \(name) aside: \(error.localizedDescription)")
                    rollback()
                    completion(false, "Could not swap in the backup. Your library was left as it was.")
                    return
                }
            }
            swapped.append(name)
            if hasStaged {
                do {
                    try hd.moveItem(from: staged, to: live)
                } catch {
                    Logger.shared.log("[Backup] Could not move restored \(name) into place: \(error.localizedDescription)")
                    rollback()
                    completion(false, "Could not swap in the backup. Your library was left as it was.")
                    return
                }
            }
        }

        progress?("Cleaning up...", 0.94)
        for name in rootNames {
            discard("/iTunes_Control/.restore-old-\(name)")
        }
        discard(stagingPath)
        let restored = expectedFiles

        self.sendSyncFinishedNotification()
        progress?("Full restore complete.", 1)
        Logger.shared.log("[Backup] Full restore complete, restored \(restored) files")
        completion(true, "Full snapshot restored. Restart Music if it is still cached.")
    }

    func listRemoteFilesForBackupHotd0g(remotePath: String) -> [String] {
        let hd = Hotd0gFileAccess()
        let status = hd.status(at: remotePath)
        guard status.exists else { return [] }
        guard status.isDirectory else { return [remotePath] }

        guard let entries = try? hd.listDirectory(at: remotePath) else { return [] }
        var files: [String] = []
        for name in entries {
            files.append(contentsOf: listRemoteFilesForBackupHotd0g(remotePath: "\(remotePath)/\(name)"))
        }
        return files
    }

    func copyRemoteFileToLocalHotd0g(remotePath: String, localURL: URL) -> Int {
        let hd = Hotd0gFileAccess()
        guard let data = try? hd.readFile(at: remotePath), !data.isEmpty else { return 0 }
        do {
            try FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: localURL)
            return 1
        } catch {
            Logger.shared.log("[Backup] Failed saving \(remotePath) (hotd0g): \(error)")
            return 0
        }
    }

    func uploadLocalTreeToRemoteHotd0g(localURL: URL, remotePath: String, progress: ((Int, String) -> Void)? = nil) -> Int {
        var uploadedCount = 0
        return uploadLocalTreeToRemoteHotd0g(localURL: localURL, remotePath: remotePath, progress: progress, uploadedCount: &uploadedCount)
    }

    func uploadLocalTreeToRemoteHotd0g(localURL: URL, remotePath: String, progress: ((Int, String) -> Void)?, uploadedCount: inout Int) -> Int {
        let fm = FileManager.default
        let hd = Hotd0gFileAccess()
        guard let values = try? localURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]) else {
            return 0
        }

        if values.isDirectory == true {
            try? hd.createDirectory(at: remotePath)
            guard let entries = try? fm.contentsOfDirectory(at: localURL, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else {
                return 0
            }

            var uploaded = 0
            for entry in entries {
                uploaded += uploadLocalTreeToRemoteHotd0g(
                    localURL: entry,
                    remotePath: "\(remotePath)/\(entry.lastPathComponent)",
                    progress: progress,
                    uploadedCount: &uploadedCount
                )
            }
            return uploaded
        }

        guard values.isRegularFile == true,
              let data = try? Data(contentsOf: localURL) else {
            return 0
        }

        guard (try? hd.writeFile(data: data, to: remotePath)) != nil else {
            return 0
        }

        uploadedCount += 1
        progress?(uploadedCount, remotePath)
        return 1
    }

    func removeItemRecursivelyHotd0g(_ remotePath: String) throws {
        let hd = Hotd0gFileAccess()
        let status = hd.status(at: remotePath)
        guard status.exists else { return }
        if status.isDirectory {
            if let entries = try? hd.listDirectory(at: remotePath) {
                for name in entries {
                    try? removeItemRecursivelyHotd0g("\(remotePath)/\(name)")
                }
            }
        }
        try hd.removeItem(at: remotePath)
    }

    func localFilesForBackupRestore(under root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var files: [URL] = []
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true {
                files.append(fileURL)
            }
        }
        return files
    }

    func directorySize(_ root: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else {
                continue
            }
            total += values.fileSize ?? 0
        }
        return total
    }

    func countSongsInSnapshotDB(_ dbURL: URL) -> Int {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return 0 }
        defer { sqlite3_close(db) }
        
        var stmt: OpaquePointer?
        var count = 0
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM item WHERE media_type = 8", -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            sqlite3_finalize(stmt)
            if count > 0 { return count }
        } else if stmt != nil {
            sqlite3_finalize(stmt)
        }
        
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM item", -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        if stmt != nil { sqlite3_finalize(stmt) }
        return count
    }
    
    func musicFilenamesFromDatabase(_ dbURL: URL) -> Set<String> {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        
        var stmt: OpaquePointer?
        var names = Set<String>()
        
        let sql = """
        SELECT item_extra.location
        FROM item
        INNER JOIN item_extra ON item.item_pid = item_extra.item_pid
        WHERE item.media_type = 8
          AND item_extra.location != ''
        """
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_text(stmt, 0) {
                    let location = String(cString: ptr)
                    let filename = (location as NSString).lastPathComponent
                    if !filename.isEmpty {
                        names.insert(filename)
                    }
                }
            }
        }
        if stmt != nil { sqlite3_finalize(stmt) }
        
        if !names.isEmpty {
            return names
        }
        
        if sqlite3_prepare_v2(db, "SELECT location FROM item_extra WHERE location != ''", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_text(stmt, 0) {
                    let location = String(cString: ptr)
                    let filename = (location as NSString).lastPathComponent
                    if !filename.isEmpty {
                        names.insert(filename)
                    }
                }
            }
        }
        if stmt != nil { sqlite3_finalize(stmt) }
        
        return names
    }
    
    func artworkPathsFromDatabase(_ dbURL: URL) -> [String] {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        
        var stmt: OpaquePointer?
        var paths = Set<String>()
        if sqlite3_prepare_v2(db, "SELECT relative_path FROM artwork WHERE relative_path != ''", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_text(stmt, 0) {
                    let rel = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rel.isEmpty {
                        paths.insert(rel)
                    }
                }
            }
        }
        if stmt != nil { sqlite3_finalize(stmt) }
        
        return paths.sorted()
    }
    
    func writeSnapshotManifest(_ lines: [String], to manifestURL: URL) {
        let content = lines.joined(separator: "\n")
        do {
            try content.write(to: manifestURL, atomically: true, encoding: .utf8)
        } catch {
            Logger.shared.log("[Backup] Failed to write snapshot manifest: \(error.localizedDescription)")
        }
    }

    func playlistsFromDatabase(_ dbURL: URL) -> [(name: String, pid: Int64, songPids: [Int64])] {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }

        var playlists: [(name: String, pid: Int64, songPids: [Int64])] = []
        let getPlaylistsQuery = "SELECT name, container_pid FROM container WHERE contained_media_type = 8 AND distinguished_kind = 0 ORDER BY name"
        var stmt: OpaquePointer?

        if sqlite3_prepare_v2(db, getPlaylistsQuery, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let namePtr = sqlite3_column_text(stmt, 0) else { continue }
                let name = String(cString: namePtr)
                let pid = sqlite3_column_int64(stmt, 1)

                var pids: [Int64] = []
                let getPidsQuery = "SELECT item_pid FROM container_item WHERE container_pid = ? ORDER BY position ASC"
                var pidStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, getPidsQuery, -1, &pidStmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(pidStmt, 1, pid)
                    while sqlite3_step(pidStmt) == SQLITE_ROW {
                        pids.append(sqlite3_column_int64(pidStmt, 0))
                    }
                }
                sqlite3_finalize(pidStmt)
                playlists.append((name, pid, pids))
            }
        }
        sqlite3_finalize(stmt)
        return playlists
    }

    func generatePlaylistM3U8Files(in snapshotDir: URL) -> Int {
        let dbURL = snapshotDir.appendingPathComponent("MediaLibrary.sqlitedb")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return 0 }

        let playlists = playlistsFromDatabase(dbURL)
        guard !playlists.isEmpty else { return 0 }

        let metadataByFilename = carrySongMetadataMapFromDatabase(dbURL)
        var metadataByItemPid: [Int64: CarrySongDBMetadata] = [:]
        for (filename, meta) in metadataByFilename {
            metadataByItemPid[meta.itemPid] = meta
            _ = filename
        }

        let playlistsDir = snapshotDir.appendingPathComponent("Playlists", isDirectory: true)
        FileManager.default.createDirectoryLogged(at: playlistsDir)

        var written = 0
        for playlist in playlists {
            let songs = playlist.songPids.compactMap { metadataByItemPid[$0] }
            guard !songs.isEmpty else { continue }

            var m3uContent = "#EXTM3U\n"
            m3uContent += "#EXT-BYETUNES-PLAYLIST:name=\(playlist.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? playlist.name)\n"

            for song in songs {
                let filename = metadataByFilename.first(where: { $0.value.itemPid == song.itemPid })?.key ?? "\(song.title).m4a"
                let t = song.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let a = song.artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let al = song.album.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let f = filename.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                m3uContent += "#EXT-BYETUNES-METADATA:title=\(t)&artist=\(a)&album=\(al)&durationMs=\(song.durationMs)&fileSize=\(song.fileSize)&remoteFilename=\(f)\n"

                let durationInSeconds = song.durationMs / 1000
                m3uContent += "#EXTINF:\(durationInSeconds),\(song.artist) - \(song.title)\n"
                m3uContent += "\(filename)\n"
            }

            let sanitizedName = Self.sanitizedExportFilenameBase(playlist.name)
            let fileURL = playlistsDir.appendingPathComponent("\(sanitizedName).m3u8")
            do {
                try m3uContent.write(to: fileURL, atomically: true, encoding: .utf8)
                written += 1
            } catch {
                Logger.shared.log("[Backup] Failed to write playlist file \(playlist.name): \(error.localizedDescription)")
            }
        }

        return written
    }
    
    func loadSnapshotMusicFilenames(snapshotDir: URL) -> Set<String> {
        let manifestURL = snapshotDir.appendingPathComponent(snapshotMusicManifestName)
        if
            let content = try? String(contentsOf: manifestURL, encoding: .utf8),
            !content.isEmpty
        {
            let set = Set(
                content
                    .split(separator: "\n")
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
            if !set.isEmpty {
                return set
            }
        }
        
        let dbURL = snapshotDir.appendingPathComponent("MediaLibrary.sqlitedb")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return [] }
        return musicFilenamesFromDatabase(dbURL)
    }
    
    func protectedFilenamesFromAllSnapshots() -> Set<String> {
        let fm = FileManager.default
        let root = snapshotsDirectoryURL
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        
        var protectedSet = Set<String>()
        for dir in entries where dir.hasDirectoryPath && dir.lastPathComponent.hasPrefix("snapshot_") {
            let names = loadSnapshotMusicFilenames(snapshotDir: dir)
            if !names.isEmpty {
                protectedSet.formUnion(names)
            }
        }
        return protectedSet
    }
    
    struct CarrySongDBMetadata {
        let itemPid: Int64
        let title: String
        let artist: String
        let album: String
        let albumPid: Int64
        let albumArtist: String
        let genre: String
        let year: Int
        let durationMs: Int
        let fileSize: Int
        let trackNumber: Int?
        let lyrics: String?
        let explicitRating: Int
        let artworkRelativePath: String?
    }
    
    func firstStringQuery(db: OpaquePointer?, sql: String, itemPid: Int64) -> String? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            if stmt != nil { sqlite3_finalize(stmt) }
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        
        sqlite3_bind_int64(stmt, 1, itemPid)
        if sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) {
            let value = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        return nil
    }
    
    func artworkPathForItemPid(db: OpaquePointer?, itemPid: Int64) -> String? {
        let candidates = [
            """
            SELECT aw.relative_path
            FROM best_artwork_token bat
            JOIN artwork aw ON aw.artwork_token = bat.available_artwork_token
            WHERE bat.entity_pid = ? AND aw.relative_path != ''
            LIMIT 1
            """,
            """
            SELECT aw.relative_path
            FROM best_artwork_token bat
            JOIN artwork aw ON aw.artwork_token = bat.fetchable_artwork_token
            WHERE bat.entity_pid = ? AND aw.relative_path != ''
            LIMIT 1
            """,
            """
            SELECT aw.relative_path
            FROM artwork_token atok
            JOIN artwork aw ON aw.artwork_token = atok.artwork_token
            WHERE atok.entity_pid = ? AND aw.relative_path != ''
            LIMIT 1
            """
        ]
        
        for sql in candidates {
            if let rel = firstStringQuery(db: db, sql: sql, itemPid: itemPid) {
                return rel
            }
        }
        return nil
    }
    
    func carrySongMetadataMapFromDatabase(_ dbURL: URL) -> [String: CarrySongDBMetadata] {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { return [:] }
        defer { sqlite3_close(db) }
        
        let sql = """
        SELECT
            i.item_pid,
            ie.location,
            ie.title,
            IFNULL(ia.item_artist, ''),
            IFNULL(al.album, ''),
            i.album_pid,
            IFNULL(aa.album_artist, ''),
            IFNULL(ge.genre, ''),
            ie.year,
            CAST(ie.total_time_ms AS INTEGER),
            ie.file_size,
            i.track_number,
            ie.content_rating
        FROM item i
        JOIN item_extra ie ON ie.item_pid = i.item_pid
        LEFT JOIN item_artist ia ON ia.item_artist_pid = i.item_artist_pid
        LEFT JOIN album al ON al.album_pid = i.album_pid
        LEFT JOIN album_artist aa ON aa.album_artist_pid = al.album_artist_pid
        LEFT JOIN genre ge ON ge.genre_id = i.genre_id
        WHERE ie.location != ''
        """
        
        var stmt: OpaquePointer?
        var map: [String: CarrySongDBMetadata] = [:]
        
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            if stmt != nil { sqlite3_finalize(stmt) }
            return [:]
        }
        defer { sqlite3_finalize(stmt) }
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let itemPid = sqlite3_column_int64(stmt, 0)
            guard let locPtr = sqlite3_column_text(stmt, 1) else { continue }
            let location = String(cString: locPtr)
            let filename = (location as NSString).lastPathComponent
            if filename.isEmpty { continue }
            
            let title = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
            let artist = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "Unknown Artist"
            let album = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "Unknown Album"
            let albumPid = sqlite3_column_int64(stmt, 5)
            let albumArtist = sqlite3_column_text(stmt, 6).map { String(cString: $0) } ?? ""
            let genre = sqlite3_column_text(stmt, 7).map { String(cString: $0) } ?? "Music"
            let year = Int(sqlite3_column_int(stmt, 8))
            let durationMs = Int(sqlite3_column_int(stmt, 9))
            let fileSize = Int(sqlite3_column_int(stmt, 10))
            let trackNumber = Int(sqlite3_column_int(stmt, 11))
            let explicitRating = Int(sqlite3_column_int(stmt, 12))
            let lyrics = firstStringQuery(
                db: db,
                sql: "SELECT lyrics FROM lyrics WHERE item_pid = ? LIMIT 1",
                itemPid: itemPid
            )
            let artworkRelativePath = artworkPathForItemPid(db: db, itemPid: itemPid)

            map[filename] = CarrySongDBMetadata(
                itemPid: itemPid,
                title: title.isEmpty ? URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent : title,
                artist: artist.isEmpty ? "Unknown Artist" : artist,
                album: album.isEmpty ? "Unknown Album" : album,
                albumPid: albumPid,
                albumArtist: albumArtist.isEmpty ? (artist.isEmpty ? "Unknown Artist" : artist) : albumArtist,
                genre: genre.isEmpty ? "Music" : genre,
                year: year > 0 ? year : Calendar.current.component(.year, from: Date()),
                durationMs: max(0, durationMs),
                fileSize: max(0, fileSize),
                trackNumber: trackNumber > 0 ? trackNumber : nil,
                lyrics: lyrics,
                explicitRating: explicitRating,
                artworkRelativePath: (artworkRelativePath?.isEmpty == false) ? artworkRelativePath : nil
            )
        }
        
        Logger.shared.log("[Backup] Carry-over metadata map loaded for \(map.count) songs")
        return map
    }
    
}
