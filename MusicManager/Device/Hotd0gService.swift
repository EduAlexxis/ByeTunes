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

    /// Load the saved carrier, or auto-generate one if none saved.
    /// Auto-generation creates a real file and bookmarks it — no user interaction.
    func loadCarrier() -> Bool {
        if let bm = savedCarrierBookmark {
            bs_set_carrier(bm)
            isConnected = true
            return true
        }
        // Auto-generate: create a file in the app's documents dir and bookmark it.
        Logger.shared.log("[Hotd0gService] No saved carrier — auto-generating from a local file")
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let carrierFile = docs.appendingPathComponent(".byetunes_carrier")
        do {
            if !FileManager.default.fileExists(atPath: carrierFile.path) {
                try "byetunes".write(to: carrierFile, atomically: true, encoding: .utf8)
            }
            let bookmark = try carrierFile.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            savedCarrierBookmark = bookmark
            bs_set_carrier(bookmark)
            isConnected = true
            Logger.shared.log("[Hotd0gService] Carrier auto-generated from \(carrierFile.lastPathComponent) (\(bookmark.count) bytes)")
            return true
        } catch {
            Logger.shared.log("[Hotd0gService] Failed to auto-generate carrier: \(error.localizedDescription)")
            return false
        }
    }

    /// Backward-compatible: ensure carrier exists without making the caller handle errors.
    func ensureCarrier() {
        loadCarrier()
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
        runPermissionSweepOnce()
    }

    /// makeDirectory() used to only fix ownership/mode on files, not the directories it
    /// created, so any directory made before that fix (e.g. older artwork hash folders)
    /// is stuck unlistable until something writes into it again. Run the recursive
    /// repair once per install so those stale directories don't have to wait for that.
    private var hasRunPermissionSweep: Bool {
        get { UserDefaults.standard.bool(forKey: "hotd0g_permission_sweep_v1") }
        set { UserDefaults.standard.set(newValue, forKey: "hotd0g_permission_sweep_v1") }
    }

    private func runPermissionSweepOnce() {
        guard !hasRunPermissionSweep else { return }
        hasRunPermissionSweep = true
        DispatchQueue.global(qos: .utility).async {
            Logger.shared.log("[Hotd0gService] Running one-time permission sweep...")
            self.repairPermissionsRecursively(at: "\(Self.mediaRoot)/iTunes_Control")
            Logger.shared.log("[Hotd0gService] Permission sweep complete")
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
        fixOwnershipAndPermissions(at: path)
        return Int(written)
    }

    /// The exploit's write path (blobswap/PhotosFileProvider traversal) can create files
    /// under a different effective owner/umask than the mobile-owned files AFC and
    /// mediaserverd expect, leaving a file that our own process can read (it issued the
    /// syscall) but that AFC and other system daemons get EPERM on. Stamp every file we
    /// write or move with the same owner/group/mode as its parent directory so it matches
    /// its untouched siblings (e.g. iTunes_Control/iTunes/*.plist).
    private func fixOwnershipAndPermissions(at path: String) {
        let parent = (path as NSString).deletingLastPathComponent
        var parentStat = stat()
        guard stat(parent, &parentStat) == 0 else { return }

        var ownStat = stat()
        let isDirectory = stat(path, &ownStat) == 0 && (ownStat.st_mode & S_IFMT) == S_IFDIR

        if chown(path, parentStat.st_uid, parentStat.st_gid) != 0 {
            Logger.shared.log("[Hotd0gService] WARNING: chown failed for \(path): errno=\(errno)")
        }
        // A directory needs its execute bit (0755) to stay listable/traversable;
        // chmod'ing it to 0644 like a file would make it unreadable via opendir().
        let mode: mode_t = isDirectory ? 0o755 : 0o644
        if chmod(path, mode) != 0 {
            Logger.shared.log("[Hotd0gService] WARNING: chmod failed for \(path): errno=\(errno)")
        }
    }

    /// One-time sweep for directories that were created by makeDirectory() before it
    /// learned to fix ownership/mode on directories (it used to only fix files). Those
    /// older directories are still stuck unlistable until something happens to write into
    /// them again. This walks the tree fixing every directory and file it can reach so
    /// stale ones don't have to wait for an unrelated write to self-heal.
    func repairPermissionsRecursively(at path: String) {
        fixOwnershipAndPermissions(at: path)
        guard let entries = try? list(path: path) else { return }
        for entry in entries {
            if entry.isDir {
                repairPermissionsRecursively(at: entry.fullPath)
            } else {
                fixOwnershipAndPermissions(at: entry.fullPath)
            }
        }
    }

    func makeDirectory(path: String) throws {
        let s = status(path: path)
        if s.exists && s.isDir {
            fixOwnershipAndPermissions(at: path)
            return
        }
        let parent = (path as NSString).deletingLastPathComponent
        if parent != path { try? makeDirectory(path: parent) }
        guard mkdir(path, 0755) == 0 || errno == EEXIST else {
            throw Hotd0gError.grantFailed("mkdir \(path): errno=\(errno)")
        }
        fixOwnershipAndPermissions(at: path)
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
        fixOwnershipAndPermissions(at: to)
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
