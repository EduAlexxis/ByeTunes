import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Device Files
extension DeviceManager {
    func getDeviceProductVersion() -> String? {
        var lockdownd: LockdowndClientHandle?
        let err = connectLockdownClient(&lockdownd)
        
        guard err == IdeviceSuccess, let client = lockdownd else {
            return nil
        }
        defer { lockdownd_client_free(client) }
        
        var plist: plist_t?
        let valErr = lockdownd_get_value(client, "ProductVersion", nil, &plist)
        
        guard valErr == IdeviceSuccess, let versionPlist = plist else {
            return nil
        }
        defer { plist_free(versionPlist) }
        
        var cString: UnsafeMutablePointer<CChar>?
        plist_get_string_val(versionPlist, &cString)
        
        if let cString = cString {
            let version = String(cString: cString)
            plist_mem_free(cString)
            return version
        }
        
        return nil
    }
    
    func getDatabaseVersion() -> DatabaseVersion {
        // In hotd0g mode we ARE the device being managed — connectLockdownClient needs
        // the RemotePairing/RSD tunnel, which hotd0g never opens (see killMusicBeforeOperation),
        // so getDeviceProductVersion() always fails here. Read the OS version locally instead.
        if case .hotd0g = transportMode {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            Logger.shared.log("[DeviceManager] Detected device version (local, hotd0g): \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
            return .ios(v.majorVersion, minor: v.minorVersion, patch: v.patchVersion)
        }

        guard let versionString = getDeviceProductVersion() else {
            Logger.shared.log("[DeviceManager] Could not detect version, defaulting to iOS 16/26 schema")
            return .ios(16)
        }

        Logger.shared.log("[DeviceManager] Detected device version: \(versionString)")
        let components = versionString.split(separator: ".").compactMap { Int($0) }
        guard let major = components.first else { return .ios(16) }
        let minor = components.count > 1 ? components[1] : 0
        let patch = components.count > 2 ? components[2] : 0

        return .ios(major, minor: minor, patch: patch)
    }

    func addSongToDevice(localURL: URL, filename: String, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] addSongToDevice called for: \(filename)")

        if case .hotd0g = transportMode {
            DispatchQueue.global(qos: .userInitiated).async {
                self.ensureHotd0gEscape()
                let needsSecurityScope = localURL.startAccessingSecurityScopedResource()
                Logger.shared.log("[DeviceManager] Security scoped access needed: \(needsSecurityScope)")
                defer { if needsSecurityScope { localURL.stopAccessingSecurityScopedResource() } }

                guard let data = try? Data(contentsOf: localURL) else {
                    Logger.shared.log("[DeviceManager] ERROR: Could not read file data from \(localURL.path)")
                    completion(false)
                    return
                }

                let remotePath = "/iTunes_Control/Music/F00/\(filename)"
                do {
                    try Hotd0gFileAccess().writeFile(data: data, to: remotePath)
                    Logger.shared.log("[DeviceManager] addSongToDevice complete (hotd0g, \(data.count) bytes)")
                    completion(true)
                } catch {
                    Logger.shared.log("[DeviceManager] hotd0g addSong failed: \(error), falling back to AFC")
                    self.addSongViaAFC(localURL: localURL, filename: filename, completion: completion)
                }
            }
            return
        }

        addSongViaAFC(localURL: localURL, filename: filename, completion: completion)
    }

    private func addSongViaAFC(localURL: URL, filename: String, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var afc: AfcClientHandle?
            var file: AfcFileHandle?
            
            let needsSecurityScope = localURL.startAccessingSecurityScopedResource()
            defer { if needsSecurityScope { localURL.stopAccessingSecurityScopedResource() } }

            self.connectAfcClient(&afc)
            guard afc != nil else {
                Logger.shared.log("[DeviceManager] ERROR: AFC client is nil")
                completion(false)
                return
            }
            
            let musicDir = "/iTunes_Control/Music/F00"
            afc_make_directory(afc, musicDir)
            
            let remotePath = "\(musicDir)/\(filename)"
            afc_file_open(afc, remotePath, AfcWrOnly, &file)
            
            guard file != nil else {
                Logger.shared.log("[DeviceManager] ERROR: Could not open remote file")
                afc_client_free(afc)
                completion(false)
                return
            }
            
            if let data = try? Data(contentsOf: localURL) {
                data.withUnsafeBytes { buffer in
                    if let base = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self) {
                        afc_file_write(file, base, data.count)
                    }
                }
            } else {
                Logger.shared.log("[DeviceManager] ERROR: Could not read file data from \(localURL.path)")
                afc_file_close(file)
                afc_client_free(afc)
                completion(false)
                return
            }
            
            afc_file_close(file)
            afc_client_free(afc)
            self.sendSyncFinishedNotification()
            Logger.shared.log("[DeviceManager] addSongToDevice complete")
            completion(true)
        }
    }
    
    
    
    func removeFileFromDevice(remotePath: String, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] removeFileFromDevice called for: \(remotePath)")

        if case .hotd0g = transportMode {
            DispatchQueue.global(qos: .userInitiated).async {
                self.ensureHotd0gEscape()
                do {
                    try Hotd0gFileAccess().removeItem(at: remotePath)
                    completion(true)
                } catch {
                    Logger.shared.log("[DeviceManager] hotd0g remove failed: \(error), falling back to AFC")
                    self.removeViaAFC(remotePath: remotePath, completion: completion)
                }
            }
            return
        }

        removeViaAFC(remotePath: remotePath, completion: completion)
    }

    private func removeViaAFC(remotePath: String, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var afc: AfcClientHandle?
            self.connectAfcClient(&afc)
            guard afc != nil else {
                Logger.shared.log("[DeviceManager] ERROR: AFC client is nil for deletion")
                completion(false)
                return
            }
            let err = afc_remove_path(afc, remotePath)
            afc_client_free(afc)
            completion(err == nil)
        }
    }
    
    
    
    func deleteMediaLibrary(completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] DELETING MEDIA LIBRARY (NUKE)...")

        if case .hotd0g = transportMode {
            DispatchQueue.global(qos: .userInitiated).async {
                guard self.killMusicBeforeOperation() else {
                    Logger.shared.log("[DeviceManager] Library nuke cancelled: Music not confirmed killed")
                    completion(false)
                    return
                }
                self.ensureHotd0gEscape()
                do {
                    let access = Hotd0gFileAccess()
                    // Remove and recreate iTunes_Control directory tree via POSIX
                    let base = "/private/var/mobile/Media/iTunes_Control/iTunes"
                    // Remove recursively using simple remove (non-empty dirs handled)
                    let s = access.status(at: base)
                    if s.exists {
                        // We need to remove contents first then the dir
                        let contents = try access.listDirectory(at: base)
                        for item in contents {
                            try? access.removeItem(at: "\(base)/\(item)")
                        }
                        try access.removeItem(at: base)
                    }
                    try access.createDirectory(at: base)
                    try access.createDirectory(at: "\(base)/Artwork")
                    try access.createDirectory(at: "\(base)/Artwork/Originals")
                    Logger.shared.log("[DeviceManager] Library nuke complete (hotd0g).")
                    completion(true)
                } catch {
                    Logger.shared.log("[DeviceManager] hotd0g nuke failed: \(error), falling back to AFC")
                    self.deleteViaAFC(completion: completion)
                }
            }
            return
        }

        deleteViaAFC(completion: completion)
    }

    private func deleteViaAFC(completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard self.killMusicBeforeOperation() else {
                Logger.shared.log("[DeviceManager] Delete cancelled: Music not confirmed killed")
                completion(false)
                return
            }

            var afc: AfcClientHandle?
            let connectErr = self.connectAfcClient(&afc)
            
            guard afc != nil else {
                Logger.shared.log("[DeviceManager] ERROR: AFC client is nil for library reset (Error: \(String(describing: connectErr)))")
                completion(false)
                return
            }

            _ = afc_remove_path_and_contents(afc, "/iTunes_Control/iTunes")
            _ = afc_make_directory(afc, "/iTunes_Control/iTunes")
            _ = afc_make_directory(afc, "/iTunes_Control/iTunes/Artwork")
            _ = afc_make_directory(afc, "/iTunes_Control/iTunes/Artwork/Originals")
            
            afc_client_free(afc)
            self.sendSyncFinishedNotification()
            Logger.shared.log("[DeviceManager] Library nuke complete.")
            completion(true)
        }
    }
    
}
