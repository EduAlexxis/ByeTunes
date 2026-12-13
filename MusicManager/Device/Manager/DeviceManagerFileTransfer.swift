import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - File Transfer
extension DeviceManager {
    func downloadFileFromDevice(remotePath: String, completion: @escaping (Data?) -> Void) {
        Logger.shared.log("[DeviceManager] downloadFileFromDevice called for: \(remotePath)")

        DispatchQueue.global(qos: .userInitiated).async {
            self.ensureHotd0gEscape()
            do {
                let data = try Hotd0gFileAccess().readFile(at: remotePath)
                Logger.shared.log("[DeviceManager] Downloaded \(data.count) bytes from \(remotePath) (hotd0g)")
                completion(data)
            } catch {
                Logger.shared.log("[DeviceManager] hotd0g download failed: \(error)")
                completion(nil)
            }
        }
    }

    func uploadFileToDevice(localURL: URL, remotePath: String, completion: @escaping (Bool) -> Void) {
        Logger.shared.log("[DeviceManager] uploadFileToDevice called: \(localURL.lastPathComponent) -> \(remotePath)")

        DispatchQueue.global(qos: .userInitiated).async {
            self.ensureHotd0gEscape()
            let ok = self.copyLocalFileToDevice(localURL: localURL, remotePath: remotePath)
            completion(ok)
        }
    }

    func ensureHotd0gEscape() {
        let service = Hotd0gService.shared
        guard !service.isConnected else { return }
        service.ensureCarrier()
        do {
            try service.grantITunesControl()
        } catch {
            Logger.shared.log("[DeviceManager] hotd0g escape failed: \(error)")
        }
    }

    func ensureActiveTransport(reason: String) -> Bool {
        if heartbeatReady && hasActiveTransport {
            return true
        }

        Logger.shared.log("[DeviceManager] Transport unavailable, reconnecting before \(reason)...")

        let semaphore = DispatchSemaphore(value: 0)
        var connected = false

        startHeartbeat(forceReconnect: true, userInitiated: true) { success in
            connected = success
            semaphore.signal()
        }
        semaphore.waitForTransfer()

        if !connected {
            Logger.shared.log("[DeviceManager] ERROR: Failed to reconnect transport before \(reason)")
        }

        return connected
    }

    func preferredParallelUploadCount(for totalFiles: Int) -> Int {
        guard totalFiles > 1 else { return 1 }
        let processorBudget = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 6))
        return min(totalFiles, processorBudget)
    }

    func copyLocalFileToDevice(localURL: URL, remotePath: String) -> Bool {
        let service = Hotd0gService.shared
        let finalPath = resolveITunesControlPath(remotePath)
        let tempPath = finalPath + ".tmp"
        let needsSecurity = localURL.startAccessingSecurityScopedResource()
        defer { if needsSecurity { localURL.stopAccessingSecurityScopedResource() } }
        do {
            try service.makeDirectory(path: (finalPath as NSString).deletingLastPathComponent)
            try? service.remove(path: tempPath)
            try FileManager.default.copyItem(atPath: localURL.path, toPath: tempPath)
            try? service.remove(path: finalPath)
            try service.move(from: tempPath, to: finalPath)
            return true
        } catch {
            try? service.remove(path: tempPath)
            Logger.shared.log("[DeviceManager] copy to device failed for \(remotePath): \(error)")
            return false
        }
    }

    private func runConcurrentUploads(
        count: Int,
        progressLabel: String,
        progress: @escaping (String) -> Void,
        work: @escaping (Int) -> Bool
    ) -> (success: Bool, uploadedCount: Int) {
        guard count > 0 else { return (true, 0) }
        let lock = NSLock()
        var uploaded = 0
        var failed = false
        let throttle = DispatchSemaphore(value: preferredParallelUploadCount(for: count))
        let group = DispatchGroup()

        for index in 0..<count {
            lock.lock()
            let shouldStop = failed
            lock.unlock()
            if shouldStop { break }

            throttle.wait()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer {
                    throttle.signal()
                    group.leave()
                }
                let ok = work(index)
                lock.lock()
                if ok { uploaded += 1 } else { failed = true }
                let done = uploaded
                lock.unlock()
                if ok {
                    DispatchQueue.main.async {
                        progress("\(progressLabel) \(done)/\(count)...")
                    }
                }
            }
        }
        group.wait()
        return (!failed, uploaded)
    }

    func uploadFilesToDeviceInChunks(
        _ uploads: [(localURL: URL, remotePath: String, label: String)],
        progressLabel: String,
        progress: @escaping (String) -> Void
    ) -> (success: Bool, uploadedCount: Int) {
        ensureHotd0gEscape()
        return runConcurrentUploads(count: uploads.count, progressLabel: progressLabel, progress: progress) { index in
            let upload = uploads[index]
            let ok = self.copyLocalFileToDevice(localURL: upload.localURL, remotePath: upload.remotePath)
            if !ok {
                Logger.shared.log("[DeviceManager] ERROR: upload failed for \(upload.label)")
            }
            return ok
        }
    }

    func uploadDataToDeviceInChunks(
        _ uploads: [(data: Data, remotePath: String, label: String)],
        progressLabel: String,
        progress: @escaping (String) -> Void
    ) -> (success: Bool, uploadedCount: Int) {
        ensureHotd0gEscape()
        let hd = Hotd0gFileAccess()
        return runConcurrentUploads(count: uploads.count, progressLabel: progressLabel, progress: progress) { index in
            let upload = uploads[index]
            let ok = (try? hd.writeFile(data: upload.data, to: upload.remotePath)) != nil
            if !ok {
                Logger.shared.log("[DeviceManager] ERROR: data upload failed for \(upload.label)")
            }
            return ok
        }
    }

    enum DirectoryListResult {
        case files([String])
        case confirmedMissing
        case unknown
    }

    func listFilesOrConfirmMissing(remotePath: String, completion: @escaping (DirectoryListResult) -> Void) {
        Logger.shared.log("[DeviceManager] listFilesOrConfirmMissing called for: \(remotePath)")

        DispatchQueue.global(qos: .userInitiated).async {
            self.ensureHotd0gEscape()
            do {
                let files = try Hotd0gFileAccess().listDirectory(at: remotePath)
                completion(.files(files))
            } catch {
                if (error as NSError).domain == NSCocoaErrorDomain ||
                   error.localizedDescription.contains("No such file") {
                    completion(.confirmedMissing)
                } else {
                    Logger.shared.log("[DeviceManager] hotd0g list failed: \(error)")
                    completion(.unknown)
                }
            }
        }
    }

    func listFiles(remotePath: String, completion: @escaping ([String]?) -> Void) {
        Logger.shared.log("[DeviceManager] listFiles called for: \(remotePath)")

        DispatchQueue.global(qos: .userInitiated).async {
            self.ensureHotd0gEscape()
            do {
                let files = try Hotd0gFileAccess().listDirectory(at: remotePath)
                completion(files)
            } catch {
                Logger.shared.log("[DeviceManager] hotd0g list failed: \(error)")
                completion(nil)
            }
        }
    }

    func awaitDeviceOperation(_ semaphore: DispatchSemaphore, timeoutSeconds: TimeInterval, step: String) -> Bool {
        if semaphore.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            Logger.shared.log("[DeviceManager] TIMEOUT: \(step) did not respond within \(Int(timeoutSeconds))s; aborting to avoid freeze")
            return false
        }
        return true
    }
}
