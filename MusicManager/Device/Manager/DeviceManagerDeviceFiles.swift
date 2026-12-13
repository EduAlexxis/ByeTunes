import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Device Files
extension DeviceManager {
    func getDatabaseVersion() -> DatabaseVersion {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        Logger.shared.log("[DeviceManager] Detected device version (local): \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
        return .ios(v.majorVersion, minor: v.minorVersion, patch: v.patchVersion)
    }

    func addSongToDevice(localURL: URL, filename: String, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] addSongToDevice called for: \(filename)")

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
                Logger.shared.log("[DeviceManager] addSongToDevice complete (\(data.count) bytes)")
                completion(true)
            } catch {
                Logger.shared.log("[DeviceManager] addSong failed: \(error)")
                completion(false)
            }
        }
    }

    func removeFileFromDevice(remotePath: String, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] removeFileFromDevice called for: \(remotePath)")

        DispatchQueue.global(qos: .userInitiated).async {
            self.ensureHotd0gEscape()
            do {
                try Hotd0gFileAccess().removeItem(at: remotePath)
                completion(true)
            } catch {
                Logger.shared.log("[DeviceManager] remove failed: \(error)")
                completion(false)
            }
        }
    }

    func deleteMediaLibrary(completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] DELETING MEDIA LIBRARY (NUKE)...")

        DispatchQueue.global(qos: .userInitiated).async {
            guard self.killMusicBeforeOperation() else {
                Logger.shared.log("[DeviceManager] Library nuke cancelled: Music not confirmed killed")
                completion(false)
                return
            }
            self.ensureHotd0gEscape()
            do {
                let access = Hotd0gFileAccess()
                let base = "/private/var/mobile/Media/iTunes_Control/iTunes"
                let s = access.status(at: base)
                if s.exists {
                    let contents = try access.listDirectory(at: base)
                    for item in contents {
                        try? access.removeItem(at: "\(base)/\(item)")
                    }
                    try access.removeItem(at: base)
                }
                try access.createDirectory(at: base)
                try access.createDirectory(at: "\(base)/Artwork")
                try access.createDirectory(at: "\(base)/Artwork/Originals")
                Logger.shared.log("[DeviceManager] Library nuke complete.")
                completion(true)
            } catch {
                Logger.shared.log("[DeviceManager] Library nuke failed: \(error)")
                completion(false)
            }
        }
    }

}
