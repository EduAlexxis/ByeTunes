//
//  Hotd0gService.swift
//  ByeTunes
//
//  Swift-friendly abstraction over the blobswap sandbox escape.
//  Replaces the need for a loopback VPN + AFC connection when
//  running on iOS 17.0–27.3 by exploiting VoiceShortcuts.xpc.
//
//  Uses the blobswap approach: carrier bookmark + PhotosFileProvider
//  path traversal to access /private/var/mobile/{Containers,Media}.
//

import Foundation

// MARK: - Errors

enum Hotd0gError: LocalizedError {
    case connectFailed(String)
    case grantFailed(String)
    case notConnected
    case pathNotAccessible(String)
    case readFailed(String)
    case unsupportedOS(String)
    case noCarrier

    var errorDescription: String? {
        switch self {
        case .connectFailed(let detail): return "escape: connect failed — \(detail)"
        case .grantFailed(let detail):   return "escape: grant failed — \(detail)"
        case .notConnected:              return "escape: not connected"
        case .pathNotAccessible(let p):  return "escape: path not accessible — \(p)"
        case .readFailed(let detail):    return "escape: read failed — \(detail)"
        case .unsupportedOS(let v):      return "escape: iOS \(v) not supported (needs 17.0–27.3)"
        case .noCarrier:                 return "escape: no carrier bookmark configured"
        }
    }
}

// MARK: - Hotd0gService

/// Provides direct filesystem access to `/private/var/mobile/{Media,Containers}`
/// via the blobswap PhotosFileProvider path traversal exploit.
final class Hotd0gService {

    static let shared = Hotd0gService()

    private init() {}

    /// Whether we've connected and issued at least one grant.
    private(set) var isConnected = false

    /// The prefix under which iTunes media data lives.
    static let mediaRoot = "/private/var/mobile/Media"

    /// Saved carrier bookmark data (persisted across launches).
    private var savedCarrierBookmark: Data? {
        get { UserDefaults.standard.data(forKey: "blobswap_carrier_bm") }
        set { UserDefaults.standard.set(newValue, forKey: "blobswap_carrier_bm") }
    }

    // MARK: - Carrier Setup

    /// Set up the carrier bookmark from a URL (any file/folder URL on the device).
    /// The bookmark is saved so it persists across app launches.
    /// Call this once during onboarding.
    func setCarrier(from url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else {
            throw Hotd0gError.grantFailed("could not access \(url.path)")
        }
        defer { url.stopAccessingSecurityScopedResource() }

        let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        savedCarrierBookmark = bookmark
        bs_set_carrier(bookmark)
        Logger.shared.log("[Hotd0gService] Carrier set from \(url.path)")
    }

    /// Whether a carrier bookmark has been saved.
    var hasCarrier: Bool {
        savedCarrierBookmark != nil
    }

    /// Load the saved carrier. Returns true if a valid carrier was loaded.
    func loadCarrier() -> Bool {
        guard let bm = savedCarrierBookmark else { return false }
        bs_set_carrier(bm)
        isConnected = true // the C code connects lazily
        return true
    }

    // MARK: - Grant

    /// Grant access to a path under /private/var/mobile/Media or /private/var/mobile/Containers.
    /// After this call, the path and its subtree are accessible via POSIX calls.
    func grant(path: String) throws {
        guard hasCarrier else { throw Hotd0gError.noCarrier }
        guard isSupportedOS() else {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            throw Hotd0gError.unsupportedOS("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
        }

        path.withCString { bs_grant($0) }

        // Verify the grant worked
        let s = status(path: path)
        guard s.readable else {
            throw Hotd0gError.grantFailed("\(path) still not readable after grant")
        }
        isConnected = true
        Logger.shared.log("[Hotd0gService] Granted \(path) — writable: \(s.writable)")
    }

    /// Convenience: grant access to iTunes Control paths.
    func grantITunesControl() throws {
        let paths = [
            Self.mediaRoot,
            "\(Self.mediaRoot)/iTunes_Control",
            "\(Self.mediaRoot)/iTunes_Control/iTunes",
            "\(Self.mediaRoot)/iTunes_Control/Music",
            "\(Self.mediaRoot)/iTunes_Control/iTunes/Artwork",
            "\(Self.mediaRoot)/iTunes_Control/iTunes/Artwork/Originals",
            "\(Self.mediaRoot)/iTunes_Control/Ringtones",
        ]
        for path in paths {
            let s = status(path: path)
            if s.readable && s.writable { continue }
            try? grant(path: path)
        }
    }

    /// Full escape: grant access to the widest useful paths.
    func fullEscape() throws {
        try grant(path: "/private/var/mobile/Containers")
        try grant(path: Self.mediaRoot)
        try grantITunesControl()
    }

    // MARK: - Filesystem Operations

    func status(path: String) -> (exists: Bool, isDir: Bool, readable: Bool, writable: Bool, size: UInt64) {
        var st = stat()
        let exists = stat(path, &st) == 0
        if !exists { return (false, false, false, false, 0) }
        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        return (
            exists: true,
            isDir: isDir,
            readable: access(path, R_OK) == 0,
            writable: access(path, W_OK) == 0,
            size: UInt64(st.st_size)
        )
    }

    func list(path: String) throws -> [(name: String, fullPath: String, isDir: Bool)] {
        guard let dir = opendir(path) else {
            throw Hotd0gError.pathNotAccessible(path)
        }
        defer { closedir(dir) }
        var entries: [(name: String, fullPath: String, isDir: Bool)] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen)) { cptr in
                    String(cString: cptr)
                }
            }
            if name == "." || name == ".." { continue }
            let fullPath = path.hasSuffix("/") ? "\(path)\(name)" : "\(path)/\(name)"
            let isDir = Int32(entry.pointee.d_type) == DT_DIR
            entries.append((name, fullPath, isDir))
        }
        return entries
    }

    func read(path: String, offset: UInt64 = 0, maxBytes: UInt64 = UInt64.max) throws -> Data {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw Hotd0gError.readFailed("errno=\(errno)") }
        defer { close(fd) }
        if offset > 0 { lseek(fd, off_t(offset), SEEK_SET) }
        let size = min(maxBytes, 1024 * 1024 * 100) // cap at 100MB
        var data = Data(count: Int(size))
        let got = data.withUnsafeMutableBytes { buf in
            Darwin.read(fd, buf.baseAddress, buf.count)
        }
        guard got >= 0 else { throw Hotd0gError.readFailed("errno=\(errno)") }
        data.count = got
        return data
    }

    func readEntireFile(path: String) throws -> Data {
        let s = status(path: path)
        guard s.exists, !s.isDir else { throw Hotd0gError.pathNotAccessible(path) }
        guard s.size > 0 else { return Data() }
        let chunkSize: UInt64 = 8 * 1024 * 1024
        var result = Data()
        var offset: UInt64 = 0
        while offset < s.size {
            let remaining = s.size - offset
            let thisChunk = min(remaining, chunkSize)
            let chunk = try read(path: path, offset: offset, maxBytes: thisChunk)
            result.append(chunk)
            offset += UInt64(chunk.count)
            if chunk.isEmpty { break }
        }
        return result
    }

    @discardableResult
    func write(data: Data, to path: String, offset: UInt64 = 0) throws -> Int {
        let flags = O_WRONLY | O_CREAT | (offset > 0 ? 0 : O_TRUNC)
        let fd = open(path, flags, 0644)
        guard fd >= 0 else { throw Hotd0gError.grantFailed("open for write: errno=\(errno)") }
        defer { close(fd) }
        if offset > 0 { lseek(fd, off_t(offset), SEEK_SET) }
        let written = data.withUnsafeBytes { buf in
            Darwin.write(fd, buf.baseAddress, buf.count)
        }
        guard written >= 0 else { throw Hotd0gError.grantFailed("write: errno=\(errno)") }
        return Int(written)
    }

    func makeDirectory(path: String) throws {
        let s = status(path: path)
        if s.exists && s.isDir { return }
        let parent = (path as NSString).deletingLastPathComponent
        if parent != path { try? makeDirectory(path: parent) }
        guard mkdir(path, 0755) == 0 || errno == EEXIST else {
            throw Hotd0gError.grantFailed("mkdir \(path): errno=\(errno)")
        }
    }

    func remove(path: String) throws {
        let s = status(path: path)
        guard s.exists else { return }
        let result = s.isDir ? rmdir(path) : unlink(path)
        guard result == 0 else { throw Hotd0gError.grantFailed("remove \(path): errno=\(errno)") }
    }

    func move(from: String, to: String) throws {
        guard rename(from, to) == 0 else {
            throw Hotd0gError.grantFailed("rename \(from) → \(to): errno=\(errno)")
        }
    }

    // MARK: - Helpers

    private func isSupportedOS() -> Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.majorVersion < 17 { return false }
        if v.majorVersion > 27 { return false }
        if v.majorVersion == 27 && v.minorVersion > 3 { return false }
        return true
    }
}

// MARK: - Convenience

func resolveITunesControlPath(_ afcRelative: String) -> String {
    if afcRelative.hasPrefix("/private/") || afcRelative.hasPrefix("/var/") {
        return afcRelative
    }
    if afcRelative.hasPrefix("/") {
        return "\(Hotd0gService.mediaRoot)\(afcRelative)"
    }
    return "\(Hotd0gService.mediaRoot)/\(afcRelative)"
}
