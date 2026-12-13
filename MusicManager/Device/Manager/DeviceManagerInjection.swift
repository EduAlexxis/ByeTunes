import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Injection
extension DeviceManager {
    func isLocalAudioReadable(_ url: URL) -> Bool {
        let needsSecurityScope = url.startAccessingSecurityScopedResource()
        defer {
            if needsSecurityScope {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 1) else { return false }
        return !head.isEmpty
    }

    func injectSongs(songs: [SongMetadata], progress: @escaping (String) -> Void, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] injectSongs called with \(songs.count) songs")

        DispatchQueue.global(qos: .userInitiated).async {
            var validSongs: [SongMetadata] = []
            var unreadableTitles: [String] = []
            let isBatch = songs.count > 1

            for var song in songs {
                guard self.isLocalAudioReadable(song.localURL) else {
                    Logger.shared.log("[DeviceManager] Skipping unreadable local file: \(song.localURL.lastPathComponent) (\(song.title))")
                    unreadableTitles.append(song.title)
                    continue
                }
                if song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let filename = song.localURL.lastPathComponent
                    Logger.shared.log("[DeviceManager] Sanitize: Empty title for '\(filename)', using filename.")
                    song.title = filename
                }

                if song.artist.isEmpty { song.artist = "Unknown Artist" }
                if song.album.isEmpty { song.album = "Unknown Album" }

                if isBatch && song.artist == "Unknown Artist" && song.album == "Unknown Album" {
                    Logger.shared.log("[DeviceManager] Batch Mode: Preserving song with fallback metadata '\(song.title)'")
                }

                song.hydrateArtworkFromDisk()
                if song.artworkData == nil {
                    let semaphore = DispatchSemaphore(value: 0)
                    var extractedArtwork: Data?
                    Task {
                        extractedArtwork = await SongMetadata.extractEmbeddedArtwork(from: song.localURL)
                        semaphore.signal()
                    }
                    semaphore.waitForTransfer()
                    song.artworkData = extractedArtwork
                }

                validSongs.append(song)
            }

            Logger.shared.log("[DeviceManager] Processing \(validSongs.count) songs (Sanitized).")

            if !unreadableTitles.isEmpty {
                Logger.shared.log("[DeviceManager] \(unreadableTitles.count) unreadable file(s) excluded from injection: \(unreadableTitles.prefix(5).joined(separator: ", "))")
                progress("Skipping \(unreadableTitles.count) unreadable file(s)...")
            }

            if validSongs.isEmpty {
                Logger.shared.log("[DeviceManager] ⚠️ ABORTING: No songs found.")
                DispatchQueue.main.async { completion(unreadableTitles.isEmpty) }
                return
            }
            progress("Preparing device state...")
            guard self.killMusicBeforeOperation() else {
                Logger.shared.log("[SyncLifecycle] Injection cancelled: Music not confirmed killed")
                DispatchQueue.main.async { completion(false) }
                return
            }

            let musicDir = self.resolvePrimaryMusicDirectory()
            
            Logger.shared.log("[DeviceManager] Step 0: Listing existing files in \(musicDir)")
            var onDeviceFiles: Set<String> = []
            var listResult: DirectoryListResult = .unknown
            let semFiles = DispatchSemaphore(value: 0)

            self.listFilesOrConfirmMissing(remotePath: musicDir) { result in
                listResult = result
                semFiles.signal()
            }
            guard self.awaitDeviceOperation(semFiles, timeoutSeconds: 60, step: "Listing device files") else {
                progress("Error: Device connection stalled. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }
            switch listResult {
            case .files(let files):
                onDeviceFiles = Set(files)
            case .confirmedMissing:
                onDeviceFiles = []
            case .unknown:
                Logger.shared.log("[DeviceManager] Could not confirm on-device file listing for \(musicDir) — aborting sync to avoid treating unknown as empty and wiping the library.")
                progress("Error: Could not verify device library. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }
            Logger.shared.log("[DeviceManager] Found \(onDeviceFiles.count) actual files on device")


            progress("Checking for existing library...")
            Logger.shared.log("[DeviceManager] Step 1: Downloading existing database")

            var existingDbData: Data?
            var walData: Data?
            var shmData: Data?
            let maxSnapshotAttempts = 3
            var snapshotAttempt = 0

            while true {
                snapshotAttempt += 1
                existingDbData = nil
                walData = nil
                shmData = nil

                let semaphoreDownload = DispatchSemaphore(value: 0)
                self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb") { data in
                    existingDbData = data
                    semaphoreDownload.signal()
                }
                guard self.awaitDeviceOperation(semaphoreDownload, timeoutSeconds: 180, step: "Downloading library database") else {
                    progress("Error: Device connection stalled. Try again.")
                    DispatchQueue.main.async { completion(false) }
                    return
                }

                let semWal = DispatchSemaphore(value: 0)
                self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal") { data in
                    walData = data
                    semWal.signal()
                }
                guard self.awaitDeviceOperation(semWal, timeoutSeconds: 120, step: "Downloading library WAL") else {
                    progress("Error: Device connection stalled. Try again.")
                    DispatchQueue.main.async { completion(false) }
                    return
                }

                let semShm = DispatchSemaphore(value: 0)
                self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm") { data in
                    shmData = data
                    semShm.signal()
                }
                guard self.awaitDeviceOperation(semShm, timeoutSeconds: 120, step: "Downloading library SHM") else {
                    progress("Error: Device connection stalled. Try again.")
                    DispatchQueue.main.async { completion(false) }
                    return
                }

                guard existingDbData != nil, snapshotAttempt < maxSnapshotAttempts else { break }
                if self.librarySnapshotPassesIntegrity(dbData: existingDbData, walData: walData, shmData: shmData) {
                    break
                }
                Logger.shared.log("[DeviceManager] Library snapshot failed integrity check on attempt \(snapshotAttempt)/\(maxSnapshotAttempts) (db=\(existingDbData?.count ?? 0), wal=\(walData?.count ?? 0), shm=\(shmData?.count ?? 0)) — the library may have been written while it was copied. Re-reading.")
                progress("Library was busy, reading it again (\(snapshotAttempt)/\(maxSnapshotAttempts))...")
                Thread.sleep(forTimeInterval: 3)
            }

            let hasExistingLibrary = self.hasUsableExistingLibrary(dbData: existingDbData, walData: walData, shmData: shmData)
            Logger.shared.log(
                "[DeviceManager] Existing library probe: db=\(existingDbData?.count ?? 0) bytes, wal=\(walData?.count ?? 0) bytes, shm=\(shmData?.count ?? 0) bytes, usable=\(hasExistingLibrary)"
            )
            
            
            progress("Setting up directories...")
            Logger.shared.log("[DeviceManager] Step 2: Setting up directories")
            let hd = Hotd0gFileAccess()
            for dir in ["/iTunes_Control", "/iTunes_Control/Music", musicDir,
                        "/iTunes_Control/iTunes", "/iTunes_Control/iTunes/Artwork",
                        "/iTunes_Control/iTunes/Artwork/Originals",
                        "/iTunes_Control/iTunes/Artwork/Caches", "/iTunes_Control/Artwork"] {
                try? hd.createDirectory(at: dir)
            }
            Logger.shared.log("[DeviceManager] Step 2: Directories created")

            if !hasExistingLibrary {
                let hd = Hotd0gFileAccess()
                try? hd.createDirectory(at: musicDir)
                try? hd.createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals")
            }

            var dbURL: URL
            var existingFiles = Set<String>()
            var artworkInfo: [MediaLibraryBuilder.ArtworkInfo] = []
            var songPids: [Int64] = []
            
            do {
                
                if hasExistingLibrary, let existingData = existingDbData {
                    progress("Merging with existing library...")
                    Logger.shared.log("[DeviceManager] Step 3: Merging with existing database (\(existingData.count) bytes)")
                    
                    let version = self.getDatabaseVersion()
                    let result = try MediaLibraryBuilder.addSongsToExistingDatabase(
                        existingDbData: existingData,
                        walData: walData,
                        shmData: shmData,
                        newSongs: validSongs,
                        existingOnDeviceFiles: onDeviceFiles,
                        version: version
                    )
                    dbURL = result.dbURL
                    existingFiles = result.existingFiles
                    artworkInfo = result.artworkInfo
                    songPids = result.pids
                    
                    Logger.shared.log("[DeviceManager] Existing files on device: \(existingFiles.count), artwork entries: \(artworkInfo.count)")
                } else {
                    if let existingDbData {
                        Logger.shared.log("[DeviceManager] Existing database is not usable as a merge base (\(existingDbData.count) bytes main DB, wal \(walData?.count ?? 0) bytes), creating fresh")
                    }
                    
                    progress("Creating new library...")
                    Logger.shared.log("[DeviceManager] Step 3: Creating fresh database")
                    let version = self.getDatabaseVersion()
                    let createResult = try MediaLibraryBuilder.createDatabase(songs: validSongs, version: version)
                    dbURL = createResult.dbURL
                    artworkInfo = createResult.artworkInfo
                    songPids = createResult.pids
                }
            } catch {
                
                
                Logger.shared.log("[DeviceManager] ⚠️ MERGE FAILED: \(error)")
                Logger.shared.log("[DeviceManager] Aborting to preserve existing library. User should restart their iPhone and try again.")
                progress("Error: Could not merge. Restart iPhone and retry.")
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            
            progress("Uploading songs...")
            Logger.shared.log("[DeviceManager] Step 4: Uploading \(validSongs.count) audio files")

            var uploadedCount = 0
            var skippedCount = 0

            var toUpload: [(index: Int, song: SongMetadata)] = []
            for (index, song) in validSongs.enumerated() {
                if existingFiles.contains(song.remoteFilename) {
                    Logger.shared.log("[DeviceManager] Skipping (already exists): \(song.title)")
                    skippedCount += 1
                } else {
                    toUpload.append((index, song))
                }
            }


            let uploadJobs = toUpload.map { upload in
                (
                    localURL: upload.song.localURL,
                    remotePath: "\(musicDir)/\(upload.song.remoteFilename)",
                    label: upload.song.title
                )
            }
            let uploadResult = self.uploadFilesToDeviceInChunks(
                uploadJobs,
                progressLabel: "Uploading",
                progress: progress
            )
            uploadedCount = uploadResult.uploadedCount

            if !uploadResult.success {
                DispatchQueue.main.async { completion(false) }
                return
            }

            try? Hotd0gFileAccess().createDirectory(at: "/iTunes_Control/iTunes/Artwork")
            try? Hotd0gFileAccess().createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals")

            let artworkMap = Dictionary(uniqueKeysWithValues: artworkInfo.map { ($0.itemPid, $0) })
            var artworkUploads: [(data: Data, remotePath: String, label: String)] = []

            for (originalIndex, song) in toUpload {
                guard let artworkData = song.artworkData, originalIndex < songPids.count else { continue }
                let songPid = songPids[originalIndex]
                guard let info = artworkMap[songPid] else {
                    Logger.shared.log("[DeviceManager] No artwork DB entry found for song: \(song.title)")
                    continue
                }
                let artworkRelativePath = info.artworkHash
                let folderName = artworkRelativePath.components(separatedBy: "/").first ?? "00"
                let artworkDir = "/iTunes_Control/iTunes/Artwork/Originals/\(folderName)"
                let artworkPath = "/iTunes_Control/iTunes/Artwork/Originals/\(artworkRelativePath)"

                try? Hotd0gFileAccess().createDirectory(at: artworkDir)
                artworkUploads.append((data: artworkData, remotePath: artworkPath, label: song.title))
            }

            let artworkUploadResult = self.uploadDataToDeviceInChunks(
                artworkUploads,
                progressLabel: "Uploading artwork",
                progress: progress
            )
            if !artworkUploadResult.success {
                Logger.shared.log("[DeviceManager] WARNING: Some artwork uploads failed during parallel transfer")
            }

            Logger.shared.log("[DeviceManager] Uploaded: \(uploadedCount), Skipped: \(skippedCount)")
            
            
            
            Logger.shared.log("[DeviceManager] Step 4.5: ArtworkDB generation SKIPPED - iOS handles artwork internally")

            
            
            progress("Repairing alphabetical order...")
            guard self.repairAlphabeticalOrderingInLocalDatabase(dbURL, logContext: "[DeviceManager]") else {
                progress("Error: Could not repair alphabetical order.")
                DispatchQueue.main.async { completion(false) }
                return
            }

            progress("Uploading database...")
            Logger.shared.log("[DeviceManager] Step 5: Uploading database (Atomic Upgrade)")
            
            let tempDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb.temp"
            let finalDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb"
            let shmPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm"
            let walPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal"

            var dbUploadSuccess = false
            do {
                let data = try Data(contentsOf: dbURL)
                try Hotd0gFileAccess().writeFile(data: data, to: tempDBPath)
                Logger.shared.log("[DeviceManager] Uploaded \(data.count) bytes to \(tempDBPath) (hotd0g)")
                dbUploadSuccess = true
            } catch {
                Logger.shared.log("[DeviceManager] hotd0g db upload failed: \(error)")
            }

            if !dbUploadSuccess {
                Logger.shared.log("[DeviceManager] ERROR: Failed to upload temp database")
                DispatchQueue.main.async { completion(false) }
                return
            }

            guard self.replaceRemoteMediaLibrary(
                tempDBPath: tempDBPath,
                finalDBPath: finalDBPath,
                shmPath: shmPath,
                walPath: walPath,
                logContext: "[DeviceManager]"
            ) else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            Logger.shared.log("[DeviceManager] Database swapped successfully.")

            progress("Finalizing...")
            Logger.shared.log("[DeviceManager] Step 6: Garbage Collection")
            
            let newFilenames = validSongs.map { $0.remoteFilename }
            let snapshotProtectedFiles = self.protectedFilenamesFromAllSnapshots()
            let allValidFiles = existingFiles.union(newFilenames).union(snapshotProtectedFiles)
            
            Logger.shared.log("[DeviceManager] GC Whitelist: \(allValidFiles.count) files (Old: \(existingFiles.count), New: \(newFilenames.count), SnapshotProtected: \(snapshotProtectedFiles.count))")

            self.cleanUpOrphanedFiles(validFilenames: allValidFiles, musicDir: musicDir) { deletedCount in
                if deletedCount > 0 {
                   Logger.shared.log("[DeviceManager] Garbage Collection finished. Deleted \(deletedCount) orphaned files.")
                } else {
                   Logger.shared.log("[DeviceManager] Garbage Collection finished. No orphans found.")
                }
                
                Logger.shared.log("[DeviceManager] Step 7: Sending sync notification")
                self.sendSyncFinishedNotification()
                
                progress("Complete! Restart your iPhone.")
                Logger.shared.log("[DeviceManager] Injection complete!")
                DispatchQueue.main.async { completion(true) }
            }
        }
    }

    
    
    func injectSongsAsPlaylist(songs: [SongMetadata], playlistName: String? = nil, targetPlaylistPid: Int64? = nil, progress: @escaping (String) -> Void, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] injectSongsAsPlaylist called with \(songs.count) songs, playlist: '\(playlistName ?? "Existing")'")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var validSongs: [SongMetadata] = []
            var unreadableCount = 0
            for var song in songs {
                guard self?.isLocalAudioReadable(song.localURL) ?? true else {
                    Logger.shared.log("[DeviceManager] Skipping unreadable local file: \(song.localURL.lastPathComponent) (\(song.title))")
                    unreadableCount += 1
                    continue
                }
                if song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let filename = song.localURL.lastPathComponent
                    song.title = filename
                }
                if song.artist.isEmpty { song.artist = "Unknown Artist" }
                if song.album.isEmpty { song.album = "Unknown Album" }
                song.hydrateArtworkFromDisk()
                if song.artworkData == nil {
                    let semaphore = DispatchSemaphore(value: 0)
                    var extractedArtwork: Data?
                    Task {
                        extractedArtwork = await SongMetadata.extractEmbeddedArtwork(from: song.localURL)
                        semaphore.signal()
                    }
                    semaphore.waitForTransfer()
                    song.artworkData = extractedArtwork
                }
                validSongs.append(song)
            }

            if unreadableCount > 0 {
                Logger.shared.log("[DeviceManager] \(unreadableCount) unreadable file(s) excluded from playlist injection")
                progress("Skipping \(unreadableCount) unreadable file(s)...")
            }

            if validSongs.isEmpty {
                Logger.shared.log("[DeviceManager] ⚠️ ABORTING: No songs for playlist.")
                DispatchQueue.main.async { completion(unreadableCount == 0) }
                return
            }
        
            guard let self = self else { return }
            let musicDir = self.resolvePrimaryMusicDirectory()
            
            
            Logger.shared.log("[DeviceManager] Step 0: Listing existing files in \(musicDir)")
            var onDeviceFiles: Set<String> = []
            var listResult: DirectoryListResult = .unknown
            let semFiles = DispatchSemaphore(value: 0)

            self.listFilesOrConfirmMissing(remotePath: musicDir) { result in
                listResult = result
                semFiles.signal()
            }
            guard self.awaitDeviceOperation(semFiles, timeoutSeconds: 60, step: "Listing device files (playlist)") else {
                progress("Error: Device connection stalled. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }
            switch listResult {
            case .files(let files):
                onDeviceFiles = Set(files)
            case .confirmedMissing:
                onDeviceFiles = []
            case .unknown:
                Logger.shared.log("[DeviceManager] Could not confirm on-device file listing for \(musicDir) — aborting sync to avoid treating unknown as empty and wiping the library.")
                progress("Error: Could not verify device library. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }
            Logger.shared.log("[DeviceManager] Found \(onDeviceFiles.count) actual files on device")


            progress("Checking for existing library...")
            Logger.shared.log("[DeviceManager] Step 1: Downloading existing database")

            let semaphoreDownload = DispatchSemaphore(value: 0)
            var existingDbData: Data?
            var walData: Data?
            var shmData: Data?

            self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb") { data in
                existingDbData = data
                semaphoreDownload.signal()
            }
            guard self.awaitDeviceOperation(semaphoreDownload, timeoutSeconds: 180, step: "Downloading library database (playlist)") else {
                progress("Error: Device connection stalled. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }


            let semWal = DispatchSemaphore(value: 0)
            self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal") { data in
                walData = data
                semWal.signal()
            }
            guard self.awaitDeviceOperation(semWal, timeoutSeconds: 120, step: "Downloading library WAL (playlist)") else {
                progress("Error: Device connection stalled. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }

            let semShm = DispatchSemaphore(value: 0)
            self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm") { data in
                shmData = data
                semShm.signal()
            }
            guard self.awaitDeviceOperation(semShm, timeoutSeconds: 120, step: "Downloading library SHM (playlist)") else {
                progress("Error: Device connection stalled. Try again.")
                DispatchQueue.main.async { completion(false) }
                return
            }

            let hasExistingLibrary = self.hasUsableExistingLibrary(dbData: existingDbData, walData: walData, shmData: shmData)
            Logger.shared.log(
                "[DeviceManager] Existing playlist library probe: db=\(existingDbData?.count ?? 0) bytes, wal=\(walData?.count ?? 0) bytes, shm=\(shmData?.count ?? 0) bytes, usable=\(hasExistingLibrary)"
            )
            
            
            try? Hotd0gFileAccess().createDirectory(at: musicDir)
            try? Hotd0gFileAccess().createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals")
            
            
            var dbURL: URL
            var existingFiles = Set<String>()
            var artworkInfo: [MediaLibraryBuilder.ArtworkInfo] = []

            
            do {
                if hasExistingLibrary, let existingData = existingDbData {
                    progress("Merging with existing library...")
                    Logger.shared.log("[DeviceManager] Step 3: Merging with existing database (\(existingData.count) bytes)")
                    
                    let version = self.getDatabaseVersion()
                    let result = try MediaLibraryBuilder.addSongsToExistingDatabase(
                        existingDbData: existingData,
                        walData: walData,
                        shmData: shmData,
                        newSongs: validSongs, 
                        playlistName: playlistName,
                        targetPlaylistPid: targetPlaylistPid,
                        existingOnDeviceFiles: onDeviceFiles,
                        version: version
                    )
                    dbURL = result.dbURL
                    existingFiles = result.existingFiles
                    artworkInfo = result.artworkInfo

                } else {
                    if let existingDbData {
                        Logger.shared.log("[DeviceManager] Existing playlist database is not usable as a merge base (\(existingDbData.count) bytes main DB, wal \(walData?.count ?? 0) bytes), creating fresh")
                    }
                    progress("Creating new library with playlist...")
                    Logger.shared.log("[DeviceManager] Step 3: Creating fresh database with playlist")
                    let version = self.getDatabaseVersion()
                    let createResult = try MediaLibraryBuilder.createDatabase(songs: validSongs, version: version, playlistName: playlistName)
                    dbURL = createResult.dbURL
                    artworkInfo = createResult.artworkInfo

                }
            } catch {
                Logger.shared.log("[DeviceManager] ⚠️ PLAYLIST MERGE FAILED: \(error)")
                Logger.shared.log("[DeviceManager] Aborting to preserve existing library. User should restart their iPhone and try again.")
                progress("Error: Could not merge. Restart iPhone and retry.")
                DispatchQueue.main.async { completion(false) }
                return
            }

            progress("Preparing device state...")
            guard self.killMusicBeforeOperation() else {
                Logger.shared.log("[SyncLifecycle] Playlist injection cancelled: Music not confirmed killed")
                DispatchQueue.main.async { completion(false) }
                return
            }

            progress("Uploading songs...")
            
            var uploadedCount = 0

            let songsToUpload = validSongs.filter { !existingFiles.contains($0.remoteFilename) }

            let uploadJobs = songsToUpload.map { song in
                (
                    localURL: song.localURL,
                    remotePath: "\(musicDir)/\(song.remoteFilename)",
                    label: song.title
                )
            }
            let uploadResult = self.uploadFilesToDeviceInChunks(
                uploadJobs,
                progressLabel: "Uploading",
                progress: progress
            )
            uploadedCount = uploadResult.uploadedCount

            if !uploadResult.success {
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            

            var artworkUploads: [(data: Data, remotePath: String, label: String)] = []
            try? Hotd0gFileAccess().createDirectory(at: "/iTunes_Control/iTunes/Artwork")
            try? Hotd0gFileAccess().createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals")

            var artworkIndex = 0
            for song in validSongs {
                if existingFiles.contains(song.remoteFilename) { continue }
                guard let artworkData = song.artworkData, artworkIndex < artworkInfo.count else { continue }

                let info = artworkInfo[artworkIndex]
                let artworkRelativePath = info.artworkHash
                let folderName = artworkRelativePath.components(separatedBy: "/").first ?? "00"
                let artworkPath = "/iTunes_Control/iTunes/Artwork/Originals/\(artworkRelativePath)"
                try? Hotd0gFileAccess().createDirectory(at: "/iTunes_Control/iTunes/Artwork/Originals/\(folderName)")
                artworkUploads.append((data: artworkData, remotePath: artworkPath, label: song.title))
                artworkIndex += 1
            }

            let artworkUploadResult = self.uploadDataToDeviceInChunks(
                artworkUploads,
                progressLabel: "Uploading artwork",
                progress: progress
            )
            if !artworkUploadResult.success {
                Logger.shared.log("[DeviceManager] WARNING: Some playlist artwork uploads failed during parallel transfer")
            }


            progress("Repairing alphabetical order...")
            guard self.repairAlphabeticalOrderingInLocalDatabase(dbURL, logContext: "[DeviceManager] Playlist injection") else {
                progress("Error: Could not repair alphabetical order.")
                DispatchQueue.main.async { completion(false) }
                return
            }

            progress("Uploading database...")
            Logger.shared.log("[DeviceManager] Step 5: Uploading database (Atomic Upgrade)")
            
            let tempDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb.temp"
            let finalDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb"
            let shmPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm"
            let walPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal"
            
            
            var dbUploadSuccess = false
            do {
                let data = try Data(contentsOf: dbURL)
                try Hotd0gFileAccess().writeFile(data: data, to: tempDBPath)
                Logger.shared.log("[DeviceManager] Uploaded \(data.count) bytes to \(tempDBPath) (hotd0g)")
                dbUploadSuccess = true
            } catch {
                Logger.shared.log("[DeviceManager] hotd0g db upload failed: \(error)")
            }
            
            if !dbUploadSuccess {
                Logger.shared.log("[DeviceManager] ERROR: Failed to upload temp database")
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            
            guard self.replaceRemoteMediaLibrary(
                tempDBPath: tempDBPath,
                finalDBPath: finalDBPath,
                shmPath: shmPath,
                walPath: walPath,
                logContext: "[DeviceManager]"
            ) else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            Logger.shared.log("[DeviceManager] Database swapped successfully.")
            
            if !dbUploadSuccess {
                Logger.shared.log("[DeviceManager] ERROR: Failed to upload database")
                DispatchQueue.main.async { completion(false) }
                return
            }
            
            
            progress("Finalizing...")
            self.sendSyncFinishedNotification()
            
            progress("Playlist '\(playlistName ?? "Unknown")' updated!")
            Logger.shared.log("[DeviceManager] Playlist injection complete!")
            DispatchQueue.main.async { completion(true) }
        }
    }
    
    func fetchPlaylists(completion: @escaping ([(name: String, pid: Int64)]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self, self.heartbeatReady else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            
            var dbData: Data?
            let sem = DispatchSemaphore(value: 0)
            
            self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb") { data in
                dbData = data
                sem.signal()
            }
            sem.waitForTransfer()

            let semWal = DispatchSemaphore(value: 0)
            var walData: Data?
            self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal") { data in
                walData = data
                semWal.signal()
            }
            semWal.waitForTransfer()

            let semShm = DispatchSemaphore(value: 0)
            var shmData: Data?
            self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm") { data in
                shmData = data
                semShm.signal()
            }
            semShm.waitForTransfer()

            guard let playlists = self.withStagedMediaLibrary(dbData: dbData, walData: walData, shmData: shmData, label: "playlist_fetch_basic", { dbURL in
                MediaLibraryBuilder.extractPlaylists(fromDbPath: dbURL.path)
            }) else {
                Logger.shared.log("[DeviceManager] Failed to download DB for playlist fetch")
                DispatchQueue.main.async { completion([]) }
                return
            }

            DispatchQueue.main.async { completion(playlists) }
        }
    }
    
    
    
}
