import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Repair
extension DeviceManager {
    func runDatabaseRepairDoctor(progress: @escaping (String, Double?) -> Void, completion: @escaping (Bool, String) -> Void) {
        let token = beginRepairOperation()
        progress("Connecting to device...", 0.05)
        startHeartbeat(forceReconnect: !shouldKeepTunnel, userInitiated: true) { success in
            if self.isRepairOperationCancelled(token) {
                completion(false, "Repair cancelled.")
                return
            }
            guard success else {
                completion(false, "Connection failed. Please check pairing file.")
                return
            }

            DispatchQueue.global(qos: .userInitiated).async {
                self.executeDatabaseRepairDoctor(operationToken: token, progress: progress, completion: completion)
            }
        }
    }

    func fixAlphabeticalOrdering(progress: @escaping (String) -> Void, completion: @escaping (Bool, String) -> Void) {
        let operationToken = beginRepairOperation()
        DispatchQueue.global(qos: .userInitiated).async {
            guard self.ensureActiveTransport(reason: "repairing alphabetical song ordering") else {
                completion(false, "Device connection unavailable.")
                return
            }

            progress("Preparing alphabetical order repair...")
            guard self.killMusicBeforeOperation() else {
                completion(false, "Cancelled: Music was not confirmed killed.")
                return
            }

            guard let context = self.stageCurrentMediaLibraryForMutation(label: "alphabetical_sort_fix") else {
                completion(false, "Could not stage MediaLibrary.sqlitedb.")
                return
            }
            defer { try? FileManager.default.removeItem(at: context.tempDir) }

            if self.isRepairOperationCancelled(operationToken) {
                completion(false, "Repair cancelled.")
                return
            }

            progress("Rebuilding alphabetical order...")
            var db: OpaquePointer?
            guard sqlite3_open(context.dbURL.path, &db) == SQLITE_OK else {
                if db != nil { sqlite3_close(db) }
                completion(false, "Could not open MediaLibrary.sqlitedb.")
                return
            }

            do {
                try MediaLibraryBuilder.repairAlphabeticalOrdering(db: db)
                _ = self.sqliteExec(db, "PRAGMA wal_checkpoint(TRUNCATE)")
                _ = self.sqliteExec(db, "PRAGMA journal_mode=DELETE")
                sqlite3_close(db)
            } catch {
                sqlite3_close(db)
                Logger.shared.log("[DeviceManager] Alphabetical repair failed: \(error)")
                completion(false, "Could not rebuild alphabetical ordering.")
                return
            }

            if self.isRepairOperationCancelled(operationToken) {
                completion(false, "Cancelled.")
                return
            }

            progress("Uploading repaired library...")
            guard self.commitStagedMediaLibrary(localDbURL: context.dbURL) else {
                completion(false, "Failed to upload the repaired library.")
                return
            }

            self.sendSyncFinishedNotification()
            completion(true, "Alphabetical order repaired.")
        }
    }

    func repairAlphabeticalOrderingInLocalDatabase(_ dbURL: URL, logContext: String) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else {
            if db != nil { sqlite3_close(db) }
            Logger.shared.log("\(logContext) Automatic alphabetical repair failed: could not open staged database")
            return false
        }

        do {
            try MediaLibraryBuilder.repairAlphabeticalOrdering(db: db)
            _ = sqliteExec(db, "PRAGMA wal_checkpoint(TRUNCATE)")
            _ = sqliteExec(db, "PRAGMA journal_mode=DELETE")
            sqlite3_close(db)
            Logger.shared.log("\(logContext) Automatic alphabetical repair complete")
            return true
        } catch {
            sqlite3_close(db)
            Logger.shared.log("\(logContext) Automatic alphabetical repair failed: \(error)")
            return false
        }
    }
    
    private func directoryNames(_ path: String, afc: AfcClientHandle?) -> [String]? {
        if case .hotd0g = transportMode {
            let hd = Hotd0gFileAccess()
            let status = hd.status(at: path)
            guard status.exists else { return [] }
            guard let entries = try? hd.listDirectory(at: path) else {
                Logger.shared.log("[Doctor] Could not list \(path) (hotd0g)")
                return nil
            }
            return entries
        }
        var entries: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        var count = 0
        if let error = afc_list_directory(afc, path, &entries, &count) {
            let message = error.pointee.message.map { String(cString: $0) } ?? "No message"
            idevice_error_free(error)
            Logger.shared.log("[Doctor] Could not list \(path): \(message)")
            return message.contains("ObjectNotFound") ? [] : nil
        }
        guard let entries else { return [] }
        defer { free(entries) }
        return (0..<count).compactMap { entries[$0].map { String(cString: $0) } }.filter { $0 != "." && $0 != ".." }
    }

    func executeDatabaseRepairDoctor(operationToken: UUID, progress: @escaping (String, Double?) -> Void, completion: @escaping (Bool, String) -> Void) {
        progress("Creating database backup...", 0.1)
        
        let backupSem = DispatchSemaphore(value: 0)
        var backupMsg = ""
        var backupSuccess = false
        self.createDatabaseSnapshot(forceDbOnly: true, progress: { status, prog in
            progress("Backup: \(status)", prog != nil ? 0.1 + (prog! * 0.1) : nil)
        }) { ok, msg in
            backupSuccess = ok
            backupMsg = msg
            backupSem.signal()
        }
        backupSem.waitForTransfer()
        
        guard backupSuccess else {
            completion(false, "Backup failed: \(backupMsg). Aborting repair for safety.")
            return
        }

        if isRepairOperationCancelled(operationToken) {
            completion(false, "Repair cancelled.")
            return
        }

        progress("Downloading library database...", 0.25)
        var dbData: Data?
        var walData: Data?
        var shmData: Data?
        
        let semDownload = DispatchSemaphore(value: 0)
        self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb") { data in
            dbData = data
            semDownload.signal()
        }
        semDownload.waitForTransfer()
        
        let semWal = DispatchSemaphore(value: 0)
        self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal") { data in
            walData = data
            semWal.signal()
        }
        semWal.waitForTransfer()
        
        let semShm = DispatchSemaphore(value: 0)
        self.downloadFileFromDevice(remotePath: "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm") { data in
            shmData = data
            semShm.signal()
        }
        semShm.waitForTransfer()
        
        guard let databaseData = dbData else {
            completion(false, "Failed to download MediaLibrary.sqlitedb from device.")
            return
        }
        
        progress("Analyzing music library index...", 0.35)
        var dbFilenames = Set<String>()
        var dbArtworkPaths = Set<String>()
        var dbArtworkTokens = Set<String>()
        var itemLocations: [Int64: String] = [:]
        var artworkPathsByToken: [String: String] = [:]
        
        let querySuccess = self.withStagedMediaLibrary(dbData: databaseData, walData: walData, shmData: shmData, label: "repair_doctor_query") { localDBURL -> Bool in
            var db: OpaquePointer?
            guard sqlite3_open(localDBURL.path, &db) == SQLITE_OK else {
                if db != nil { sqlite3_close(db) }
                return false
            }
            defer { sqlite3_close(db) }
            
            var errorMsg: UnsafeMutablePointer<CChar>?
            sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, &errorMsg)
            if errorMsg != nil {
                sqlite3_free(errorMsg)
            }
            
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT location FROM item_extra WHERE location != ''", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let ptr = sqlite3_column_text(stmt, 0) {
                        let loc = String(cString: ptr)
                        let filename = (loc as NSString).lastPathComponent
                        dbFilenames.insert(filename)
                    }
                }
            }
            if stmt != nil { sqlite3_finalize(stmt) }
            itemLocations = MediaLibraryBuilder.musicFolderLocations(db: db)
            
            if sqlite3_prepare_v2(db, "SELECT artwork_token, relative_path FROM artwork WHERE relative_path != ''", -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let tokenPtr = sqlite3_column_text(stmt, 0), let pathPtr = sqlite3_column_text(stmt, 1) {
                        let token = String(cString: tokenPtr)
                        let path = String(cString: pathPtr)
                        artworkPathsByToken[token] = path
                        dbArtworkPaths.insert(path)
                        dbArtworkTokens.insert(token)
                    }
                }
            }
            if stmt != nil { sqlite3_finalize(stmt) }
            
            return true
        }
        
        guard querySuccess == true else {
            completion(false, "Failed to parse database records.")
            return
        }

        if isRepairOperationCancelled(operationToken) {
            completion(false, "Repair cancelled.")
            return
        }

        progress("Scanning device folders...", 0.5)
        var afc: AfcClientHandle?
        if case .hotd0g = self.transportMode {
            // directoryNames/removal below use Hotd0gFileAccess directly; no AFC handle needed.
        } else {
            self.connectAfcClient(&afc)
            guard afc != nil else {
                completion(false, "Failed to establish AFC filesystem session.")
                return
            }
        }
        defer {
            if let a = afc {
                afc_client_free(a)
            }
        }
        
        let unreadableFolder = "Could not read the music folders on the device. Nothing was changed."
        var deviceAudioFiles: [String: String] = [:]
        guard let musicFolders = directoryNames("/iTunes_Control/Music", afc: afc) else {
            completion(false, unreadableFolder)
            return
        }
        var subfolders = musicFolders.filter { $0.hasPrefix("F") }.map { "/iTunes_Control/Music/\($0)" }
        
        if subfolders.isEmpty {
            subfolders.append(self.resolvePrimaryMusicDirectory())
        }
        
        for folder in subfolders {
            guard let files = directoryNames(folder, afc: afc) else {
                completion(false, unreadableFolder)
                return
            }
            for file in files where file != ".DS_Store" {
                deviceAudioFiles[file] = "\(folder)/\(file)"
            }
        }
        
        var deviceArtworkFiles: [String: String] = [:]
        let artworkRoot = "/iTunes_Control/iTunes/Artwork/Originals"
        guard let artworkFolders = directoryNames(artworkRoot, afc: afc) else {
            completion(false, unreadableFolder)
            return
        }
        
        for sub in artworkFolders where sub.count == 2 {
            guard let files = directoryNames("\(artworkRoot)/\(sub)", afc: afc) else {
                completion(false, unreadableFolder)
                return
            }
            for file in files {
                deviceArtworkFiles["\(sub)/\(file)"] = "\(artworkRoot)/\(sub)/\(file)"
            }
        }
        
        progress("Finding mismatched files...", 0.65)
        var orphanedAudioPaths: [String] = []
        for (filename, fullPath) in deviceAudioFiles {
            if !dbFilenames.contains(filename) {
                orphanedAudioPaths.append(fullPath)
            }
        }
        
        var ghostItemPids: [Int64] = []
        for (pid, location) in itemLocations {
            let filename = (location as NSString).lastPathComponent
            if !filename.isEmpty && deviceAudioFiles[filename] == nil {
                ghostItemPids.append(pid)
            }
        }
        
        var orphanedArtworkPaths: [String] = []
        for (relPath, fullPath) in deviceArtworkFiles {
            if !dbArtworkPaths.contains(relPath) {
                orphanedArtworkPaths.append(fullPath)
            }
        }
        
        var invalidArtworkTokens: [String] = []
        for (token, relPath) in artworkPathsByToken {
            if deviceArtworkFiles[relPath] == nil {
                invalidArtworkTokens.append(token)
            }
        }
        
        if isRepairOperationCancelled(operationToken) {
            completion(false, "Repair cancelled.")
            return
        }

        progress("Cleaning orphaned storage...", 0.75)
        var deletedOrphanAudio = 0
        var deletedOrphanArtwork = 0
        if case .hotd0g = self.transportMode {
            let hd = Hotd0gFileAccess()
            for path in orphanedAudioPaths {
                if (try? hd.removeItem(at: path)) != nil { deletedOrphanAudio += 1 }
            }
            for path in orphanedArtworkPaths {
                if (try? hd.removeItem(at: path)) != nil { deletedOrphanArtwork += 1 }
            }
        } else {
            for path in orphanedAudioPaths {
                let err = afc_remove_path(afc, path)
                if err == nil { deletedOrphanAudio += 1 }
                else { idevice_error_free(err) }
            }
            for path in orphanedArtworkPaths {
                let err = afc_remove_path(afc, path)
                if err == nil { deletedOrphanArtwork += 1 }
                else { idevice_error_free(err) }
            }
        }
        
        progress("Cleaning database records...", 0.85)
        var repairedDBData: Data? = nil
        let repairResult = self.withStagedMediaLibrary(dbData: databaseData, walData: walData, shmData: shmData, label: "repair_doctor_write") { localDBURL -> Bool in
            var db: OpaquePointer?
            guard sqlite3_open(localDBURL.path, &db) == SQLITE_OK else {
                if db != nil { sqlite3_close(db) }
                return false
            }
            defer {
                if db != nil { sqlite3_close(db) }
            }
            
            try? MediaLibraryBuilder.fixFutureDates(db: db)

            for pid in ghostItemPids {
                Logger.shared.log("[Doctor] DB Delete: Ghost PID \(pid)")
                MediaLibraryBuilder.deleteItemRows(db: db, pid: pid)
            }

            for token in invalidArtworkTokens {
                Logger.shared.log("[Doctor] DB Delete: Invalid Artwork Token \(token)")
                for table in ["artwork", "artwork_token"] {
                    var tokenStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, "DELETE FROM \(table) WHERE artwork_token = ?", -1, &tokenStmt, nil) == SQLITE_OK {
                        sqlite3_bind_text(tokenStmt, 1, token, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                        if sqlite3_step(tokenStmt) != SQLITE_DONE {
                            Logger.shared.log("[Doctor] SQL Error deleting token from \(table): \(String(cString: sqlite3_errmsg(db)))")
                        }
                    }
                    sqlite3_finalize(tokenStmt)
                }
            }

            var errorMsg: UnsafeMutablePointer<CChar>?
            sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, &errorMsg)
            if errorMsg != nil {
                sqlite3_free(errorMsg)
            }
            sqlite3_exec(db, "PRAGMA journal_mode=DELETE", nil, nil, nil)
            
            sqlite3_close(db)
            db = nil
            
            repairedDBData = try? Data(contentsOf: localDBURL)
            return repairedDBData != nil
        }
        
        guard repairResult == true, let repairedData = repairedDBData else {
            completion(false, "Failed to compile repaired database.")
            return
        }
        
        progress("Staging database update...", 0.9)
        let localTempURL = FileManager.default.temporaryDirectory.appendingPathComponent("repairedMediaLibrary.sqlitedb")
        try? FileManager.default.removeItem(at: localTempURL)
        do {
            try repairedData.write(to: localTempURL)
        } catch {
            completion(false, "Failed to write local database copy.")
            return
        }
        defer { try? FileManager.default.removeItem(at: localTempURL) }
        
        let tempDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb.temp"
        let finalDBPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb"
        let shmPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-shm"
        let walPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb-wal"

        guard self.killMusicBeforeOperation() else {
            completion(false, "Cancelled: Music was not confirmed killed.")
            return
        }

        if case .hotd0g = self.transportMode {
            guard let localData = try? Data(contentsOf: localTempURL),
                  (try? Hotd0gFileAccess().writeFile(data: localData, to: tempDBPath)) != nil else {
                completion(false, "Failed to upload staged database.")
                return
            }
            guard self.replaceRemoteMediaLibrary(
                tempDBPath: tempDBPath,
                finalDBPath: finalDBPath,
                shmPath: shmPath,
                walPath: walPath,
                logContext: "[Doctor]"
            ) else {
                completion(false, "Failed to swap database on device.")
                return
            }
        } else {
            let dbUploadSuccess = self.uploadFileToDeviceWithReconnect(localURL: localTempURL, remotePath: tempDBPath, afc: &afc)
            guard dbUploadSuccess else {
                completion(false, "Failed to upload staged database.")
                return
            }

            guard let finalAfc = afc, self.replaceRemoteMediaLibrary(
                tempDBPath: tempDBPath,
                finalDBPath: finalDBPath,
                shmPath: shmPath,
                walPath: walPath,
                afc: finalAfc,
                logContext: "[Doctor]"
            ) else {
                completion(false, "Failed to swap database on device.")
                return
            }
        }

        progress("Swapping databases...", 0.95)
        self.sendSyncFinishedNotification()
        
        let summary = "Cleaned up \(deletedOrphanAudio) orphaned audio files, \(deletedOrphanArtwork) orphaned cover arts, \(ghostItemPids.count) ghost songs, and \(invalidArtworkTokens.count) broken artwork entries."
        completion(true, summary)
    }
    
}
