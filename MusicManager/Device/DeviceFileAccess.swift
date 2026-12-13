//
//  DeviceFileAccess.swift
//  ByeTunes
//
//  Abstract protocol for device file access — supports both AFC (legacy
//  loopback VPN) and hotd0g (sandbox escape) backends.
//

import Foundation

// MARK: - Protocol

protocol DeviceFileAccess: AnyObject {
    /// Whether this transport is currently available.
    var isAvailable: Bool { get }

    /// Read the entire contents of a remote file.
    func readFile(at path: String) throws -> Data

    /// Write data to a remote file, overwriting if it exists.
    func writeFile(data: Data, to path: String) throws

    /// List files in a remote directory.
    func listDirectory(at path: String) throws -> [String]

    /// Check whether a path exists and is accessible.
    func status(at path: String) -> (exists: Bool, isDirectory: Bool, isReadable: Bool, isWritable: Bool)

    /// Create a directory (including parents).
    func createDirectory(at path: String) throws

    /// Remove a file or empty directory.
    func removeItem(at path: String) throws

    /// Move/rename a file.
    func moveItem(from: String, to: String) throws

    /// Atomically replace a file (write to temp, then rename).
    func atomicallyReplaceFile(data: Data, at path: String) throws
}

// MARK: - Hotd0g FileAccess Implementation

final class Hotd0gFileAccess: DeviceFileAccess {
    private let service = Hotd0gService.shared

    var isAvailable: Bool {
        service.isConnected
    }

    func readFile(at path: String) throws -> Data {
        let resolved = resolvePath(path)
        return try service.readEntireFile(path: resolved)
    }

    func writeFile(data: Data, to path: String) throws {
        let resolved = resolvePath(path)
        // Ensure parent directory exists
        let parent = (resolved as NSString).deletingLastPathComponent
        try service.makeDirectory(path: parent)
        // Remove existing file if present
        try? service.remove(path: resolved)
        // Write via a temp file for atomicity (rename is atomic on same fs)
        let tempPath = resolved + ".tmp"
        try? service.remove(path: tempPath)
        let written = try service.write(data: data, to: tempPath)
        guard written == data.count else {
            throw Hotd0gError.grantFailed("wrote \(written)/\(data.count) bytes")
        }
        try service.move(from: tempPath, to: resolved)
    }

    func listDirectory(at path: String) throws -> [String] {
        let resolved = resolvePath(path)
        let entries = try service.list(path: resolved)
        return entries.map { $0.name }
    }

    func status(at path: String) -> (exists: Bool, isDirectory: Bool, isReadable: Bool, isWritable: Bool) {
        let resolved = resolvePath(path)
        let s = service.status(path: resolved)
        return (s.exists, s.isDir, s.readable, s.writable)
    }

    func createDirectory(at path: String) throws {
        let resolved = resolvePath(path)
        try service.makeDirectory(path: resolved)
    }

    func removeItem(at path: String) throws {
        let resolved = resolvePath(path)
        try service.remove(path: resolved)
    }

    func moveItem(from: String, to: String) throws {
        let resolvedFrom = resolvePath(from)
        let resolvedTo = resolvePath(to)
        // Ensure parent of destination exists
        let parent = (resolvedTo as NSString).deletingLastPathComponent
        try? service.makeDirectory(path: parent)
        try service.move(from: resolvedFrom, to: resolvedTo)
    }

    func atomicallyReplaceFile(data: Data, at path: String) throws {
        let resolved = resolvePath(path)
        let tempPath = resolved + ".tmp"
        try? service.remove(path: tempPath)
        let written = try service.write(data: data, to: tempPath)
        guard written == data.count else {
            throw Hotd0gError.grantFailed("atomic write: \(written)/\(data.count) bytes")
        }
        try service.move(from: tempPath, to: resolved)
    }

    /// Convert a legacy AFC-style path (/iTunes_Control/...) to an absolute
    /// POSIX path (/private/var/mobile/Media/iTunes_Control/...).
    private func resolvePath(_ path: String) -> String {
        if path.hasPrefix("/private/") || path.hasPrefix("/var/") {
            return path
        }
        // AFC-style relative path
        if path.hasPrefix("/") {
            return "/private/var/mobile/Media\(path)"
        }
        return "/private/var/mobile/Media/\(path)"
    }
}

// MARK: - AFC FileAccess Implementation

/// Thin wrapper around DeviceManager's existing AFC-based file methods.
/// Keeps all the existing logic (reconnect, retry, etc.) intact.
final class AfcFileAccess: DeviceFileAccess {
    private weak var dm: DeviceManager?

    init(deviceManager: DeviceManager) {
        self.dm = deviceManager
    }

    var isAvailable: Bool {
        dm?.hasActiveTransport ?? false
    }

    func readFile(at path: String) throws -> Data {
        guard let dm else { throw Hotd0gError.notConnected }
        let sem = DispatchSemaphore(value: 0)
        var result: Data?
        var error: Error?
        dm.downloadFileFromDevice(remotePath: path) { data in
            if let data {
                result = data
            } else {
                error = Hotd0gError.grantFailed("download failed for \(path)")
            }
            sem.signal()
        }
        sem.waitForTransfer()
        if let error { throw error }
        guard let result else { throw Hotd0gError.grantFailed("no data from \(path)") }
        return result
    }

    func writeFile(data: Data, to path: String) throws {
        guard let dm else { throw Hotd0gError.notConnected }
        let sem = DispatchSemaphore(value: 0)
        var error: Error?
        var afc: AfcClientHandle?
        dm.connectAfcClient(&afc)
        guard afc != nil else { throw Hotd0gError.grantFailed("AFC connect failed") }
        defer { afc_client_free(afc) }
        if !dm.uploadDataToDevice(data, remotePath: path, afc: afc) {
            throw Hotd0gError.grantFailed("upload failed for \(path)")
        }
    }

    func listDirectory(at path: String) throws -> [String] {
        guard let dm else { throw Hotd0gError.notConnected }
        let sem = DispatchSemaphore(value: 0)
        var result: [String]?
        dm.listFiles(remotePath: path) { files in
            result = files
            sem.signal()
        }
        sem.waitForTransfer()
        guard let files = result else { throw Hotd0gError.grantFailed("list failed for \(path)") }
        return files
    }

    func status(at path: String) -> (exists: Bool, isDirectory: Bool, isReadable: Bool, isWritable: Bool) {
        // AFC doesn't have a direct stat — try to list the parent
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        guard let files = try? listDirectory(at: parent) else {
            return (false, false, false, false)
        }
        let found = files.contains(name)
        // For AFC we assume read+write if accessible
        return (found, false, found, found)
    }

    func createDirectory(at path: String) throws {
        guard let dm else { throw Hotd0gError.notConnected }
        var afc: AfcClientHandle?
        dm.connectAfcClient(&afc)
        guard afc != nil else { throw Hotd0gError.grantFailed("AFC connect failed") }
        defer { afc_client_free(afc) }
        dm.ensureRemoteDirectoryExists(path, afc: afc)
    }

    func removeItem(at path: String) throws {
        guard let dm else { throw Hotd0gError.notConnected }
        let sem = DispatchSemaphore(value: 0)
        dm.removeFileFromDevice(remotePath: path) { _ in sem.signal() }
        sem.waitForTransfer()
    }

    func moveItem(from: String, to: String) throws {
        var afc: AfcClientHandle?
        dm?.connectAfcClient(&afc)
        guard let afc else { throw Hotd0gError.grantFailed("AFC connect failed") }
        defer { afc_client_free(afc) }
        let err = afc_rename_path(afc, from, to)
        if let err {
            let msg = err.pointee.message != nil ? String(cString: err.pointee.message!) : "unknown"
            idevice_error_free(err)
            throw Hotd0gError.grantFailed("rename failed: \(msg)")
        }
    }

    func atomicallyReplaceFile(data: Data, at path: String) throws {
        guard let dm else { throw Hotd0gError.notConnected }
        var afc: AfcClientHandle?
        dm.connectAfcClient(&afc)
        guard afc != nil else { throw Hotd0gError.grantFailed("AFC connect failed") }
        defer { afc_client_free(afc) }
        if !dm.replaceRemoteFileAtomically(data, remotePath: path, afc: afc) {
            throw Hotd0gError.grantFailed("atomic replace failed for \(path)")
        }
    }
}
