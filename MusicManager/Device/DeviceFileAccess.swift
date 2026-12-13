import Foundation

// MARK: - Protocol

protocol DeviceFileAccess: AnyObject {
    var isAvailable: Bool { get }

    func readFile(at path: String) throws -> Data

    func writeFile(data: Data, to path: String) throws

    func listDirectory(at path: String) throws -> [String]

    func status(at path: String) -> (exists: Bool, isDirectory: Bool, isReadable: Bool, isWritable: Bool)

    func createDirectory(at path: String) throws

    func removeItem(at path: String) throws

    func moveItem(from: String, to: String) throws

    func atomicallyReplaceFile(data: Data, at path: String) throws
}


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
        let parent = (resolved as NSString).deletingLastPathComponent
        try service.makeDirectory(path: parent)
        try? service.remove(path: resolved)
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

    private func resolvePath(_ path: String) -> String {
        return resolveITunesControlPath(path)
    }
}
