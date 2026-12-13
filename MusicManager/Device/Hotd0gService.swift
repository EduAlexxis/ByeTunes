//
//  Hotd0gService.swift
//  ByeTunes
//
//  Swift-friendly abstraction over the hotd0g sandbox escape.
//  Replaces the need for a loopback VPN + AFC connection when
//  running on iOS 15.0–27.3 (RC) by exploiting VoiceShortcuts.xpc
//  to gain direct filesystem access.
//

import Foundation
import os.log

// MARK: - Errors

enum Hotd0gError: LocalizedError {
    case connectFailed(String)
    case grantFailed(String)
    case notConnected
    case pathNotAccessible(String)
    case readFailed(String)
    case unsupportedOS(String)

    var errorDescription: String? {
        switch self {
        case .connectFailed(let detail): return "hotd0g: connect failed — \(detail)"
        case .grantFailed(let detail):   return "hotd0g: grant failed — \(detail)"
        case .notConnected:              return "hotd0g: not connected to VoiceShortcuts.xpc"
        case .pathNotAccessible(let p):  return "hotd0g: path not accessible — \(p)"
        case .readFailed(let detail):    return "hotd0g: read failed — \(detail)"
        case .unsupportedOS(let v):      return "hotd0g: iOS \(v) is not supported (requires 15.0–27.3 RC)"
        }
    }
}

// MARK: - Hotd0gService

/// Provides direct filesystem access to `/private/var/mobile/Media/iTunes_Control/`
/// and related paths via the hotd0g sandbox escape, replacing the AFC + VPN approach.
final class Hotd0gService {

    static let shared = Hotd0gService()

    private init() {}

    /// Whether we've connected and have at least one grant active.
    private(set) var isConnected = false

    /// The prefix under which iTunes media data lives.
    static let mediaRoot = "/private/var/mobile/Media"

    // MARK: - Connection

    /// Connect to `com.apple.siri.VoiceShortcuts.xpc`.
    /// Must be called before any grant operation.
    func connect() throws {
        guard isSupportedOS() else {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            throw Hotd0gError.unsupportedOS("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
        }

        hd_set_logger { line in
            Logger.shared.log("[hotd0g] \(line)")
        }

        let result = hd_connect() as NSDictionary? ?? [:]
        guard (result["ok"] as? Bool) == true else {
            let err = result["error"] as? String ?? "unknown error"
            throw Hotd0gError.connectFailed(err)
        }

        isConnected = true
        Logger.shared.log("[Hotd0gService] Connected: \(result["control"] as? String ?? "")")
    }

    // MARK: - Grants

    /// Grant access to a specific path via regular bookmark resolution.
    /// The path must already be stat-able (i.e., not sandbox-hidden).
    @discardableResult
    func grant(path: String) throws -> Bool {
        guard isConnected else { throw Hotd0gError.notConnected }
        let result = hd_grant(path) as NSDictionary? ?? [:]
        guard (result["ok"] as? Bool) == true else {
            let detail = result["error"] as? String ?? result["stage"] as? String ?? "unknown"
            throw Hotd0gError.grantFailed(detail)
        }
        let tokenClass = result["tokenClass"] as? String ?? "unknown"
        Logger.shared.log("[Hotd0gService] Granted \(path) — token: \(tokenClass)")
        return tokenClass == "read-write"
    }

    /// Grant access to a path via PhotosFileProvider path traversal.
    /// Works on paths under `/private/var/mobile/Media` and `/private/var/mobile/Containers`.
    @discardableResult
    func grantViaPhotos(path: String) throws -> Bool {
        guard isConnected else { throw Hotd0gError.notConnected }
        let result = hd_photos_grant(path) as NSDictionary? ?? [:]
        guard (result["ok"] as? Bool) == true else {
            let detail = result["error"] as? String ?? result["state"] as? String ?? "unknown"
            throw Hotd0gError.grantFailed("PhotosFileProvider: \(detail)")
        }
        let writable = result["writable"] as? Bool ?? false
        Logger.shared.log("[Hotd0gService] Photos grant for \(path) — writable: \(writable)")
        return writable
    }

    /// Grant access via LocalStorage fid=<inode> namespace.
    /// Useful for sandbox-hidden paths that can't be stat'd.
    @discardableResult
    func grantViaFid(path: String) throws -> Bool {
        guard isConnected else { throw Hotd0gError.notConnected }
        let result = hd_fid_grant(path) as NSDictionary? ?? [:]
        guard (result["ok"] as? Bool) == true else {
            let detail = result["detail"] as? String ?? result["stage"] as? String ?? "unknown"
            throw Hotd0gError.grantFailed("fid=: \(detail)")
        }
        return true
    }

    /// Convenience: grant access to the iTunes Control tree under Media.
    /// This is the primary path ByeTunes needs for music library management.
    @discardableResult
    func grantITunesControl() throws -> Bool {
        let paths = [
            "\(Self.mediaRoot)/iTunes_Control",
            "\(Self.mediaRoot)/iTunes_Control/iTunes",
            "\(Self.mediaRoot)/iTunes_Control/Music",
            "\(Self.mediaRoot)/iTunes_Control/iTunes/Artwork",
            "\(Self.mediaRoot)/iTunes_Control/iTunes/Artwork/Originals",
            "\(Self.mediaRoot)/iTunes_Control/Ringtones",
        ]
        var allGranted = true
        for path in paths {
            do {
                let writable = try grantViaPhotos(path: path)
                if !writable { allGranted = false }
            } catch {
                Logger.shared.log("[Hotd0gService] Failed to grant \(path): \(error.localizedDescription)")
                // Try fid= grant as fallback
                do {
                    try grantViaFid(path: path)
                } catch {
                    Logger.shared.log("[Hotd0gService] fid= fallback also failed for \(path): \(error.localizedDescription)")
                    allGranted = false
                }
            }
        }
        return allGranted
    }

    // MARK: - Filesystem Operations

    /// Check whether a path is accessible (exists, readable, writable).
    func status(path: String) -> (exists: Bool, isDir: Bool, readable: Bool, writable: Bool, size: UInt64) {
        let result = hd_status(path) as NSDictionary? ?? [:]
        return (
            exists: (result["exists"] as? Bool) ?? false,
            isDir: (result["isDir"] as? Bool) ?? false,
            readable: (result["readable"] as? Bool) ?? false,
            writable: (result["writable"] as? Bool) ?? false,
            size: (result["size"] as? UInt64) ?? 0
        )
    }

    /// List a directory.
    func list(path: String) throws -> [(name: String, path: String, isDir: Bool)] {
        let result = hd_list(path) as NSDictionary? ?? [:]
        guard (result["ok"] as? Bool) == true else {
            throw Hotd0gError.pathNotAccessible(path)
        }
        let entries = result["entries"] as? [[String: Any]] ?? []
        return entries.map { entry in
            (
                name: entry["name"] as? String ?? "",
                path: entry["path"] as? String ?? "",
                isDir: (entry["isDir"] as? Bool) ?? false
            )
        }
    }

    /// Read the contents of a file at the given path.
    func read(path: String, offset: UInt64 = 0, maxBytes: UInt64 = UInt64.max) throws -> Data {
        let result = hd_read(path, offset, maxBytes) as NSDictionary? ?? [:]
        guard (result["ok"] as? Bool) == true else {
            let errnoVal = result["errnoValue"] as? Int ?? -1
            throw Hotd0gError.readFailed("errno=\(errnoVal)")
        }
        return result["data"] as? Data ?? Data()
    }

    /// Read the entire file at the given path.
    func readEntireFile(path: String) throws -> Data {
        let status = self.status(path: path)
        guard status.exists, !status.isDir else {
            throw Hotd0gError.pathNotAccessible(path)
        }
        let size = status.size
        guard size > 0 else { return Data() }
        // Read in chunks for large files
        let chunkSize: UInt64 = 8 * 1024 * 1024 // 8 MB
        var resultData = Data()
        var offset: UInt64 = 0
        while offset < size {
            let remaining = size - offset
            let thisChunk = min(remaining, chunkSize)
            let chunk = try read(path: path, offset: offset, maxBytes: thisChunk)
            resultData.append(chunk)
            offset += UInt64(chunk.count)
            if chunk.isEmpty { break }
        }
        return resultData
    }

    /// Write data to a file on the device.
    /// The file must already exist and be writable (after grant).
    @discardableResult
    func write(data: Data, to path: String, offset: UInt64 = 0) throws -> Int {
        let s = self.status(path: path)
        guard s.writable else {
            throw Hotd0gError.pathNotAccessible("\(path) is not writable")
        }
        let result = hd_write(path, offset, data)
        guard result >= 0 else {
            throw Hotd0gError.grantFailed("write returned \(result)")
        }
        return Int(result)
    }

    /// Make a remote directory (recursive if needed).
    func makeDirectory(path: String) throws {
        let s = self.status(path: path)
        if s.exists && s.isDir { return }
        guard hd_make_directory(path) else {
            throw Hotd0gError.grantFailed("mkdir failed for \(path)")
        }
    }

    /// Remove a file or empty directory.
    func remove(path: String) throws {
        guard hd_remove(path) else {
            throw Hotd0gError.grantFailed("remove failed for \(path)")
        }
    }

    /// Move/rename a file.
    func move(from: String, to: String) throws {
        guard hd_rename(from, to) else {
            throw Hotd0gError.grantFailed("rename \(from) -> \(to) failed")
        }
    }

    // MARK: - Identity

    /// Get device/app identity info.
    func identity() -> [String: String] {
        let result = hd_identity() as NSDictionary? ?? [:]
        return result as! [String: String]
    }

    // MARK: - Helpers

    /// Check if the current iOS version is within the supported range (15.0–27.3 RC).
    private func isSupportedOS() -> Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.majorVersion < 15 { return false }
        if v.majorVersion > 27 { return false }
        if v.majorVersion == 27 && v.minorVersion > 3 { return false }
        return true
    }
}

// MARK: - Convenience wrappers for AFC replacement

/// Translates the old AFC-style paths to absolute media paths.
func resolveITunesControlPath(_ afcRelative: String) -> String {
    // AFC paths like /iTunes_Control/iTunes/MediaLibrary.sqlitedb
    // are actually at /private/var/mobile/Media/iTunes_Control/iTunes/MediaLibrary.sqlitedb
    if afcRelative.hasPrefix("/") {
        return "\(Hotd0gService.mediaRoot)\(afcRelative)"
    }
    return "\(Hotd0gService.mediaRoot)/\(afcRelative)"
}
