import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Music App
extension DeviceManager {
    var killMusicBeforeInjectEnabled: Bool {
        return UserDefaults.standard.object(forKey: "killMusicBeforeInject") as? Bool ?? true
    }

    var musicKillPopupSuppressed: Bool {
        get { UserDefaults.standard.bool(forKey: "musicKillPopupSuppressed") }
        set { UserDefaults.standard.set(newValue, forKey: "musicKillPopupSuppressed") }
    }

    private func postSyncLifecycleNotification(_ name: String) {
        let status = notify_post(name)
        if status != NOTIFY_STATUS_OK {
            Logger.shared.log("[MusicKill] notify_post(\(name)) failed: \(status)")
        }
    }

    func quiesceMusicAppForSync() {
        postSyncLifecycleNotification("com.apple.itunes-mobdev.syncWillStart")
        postSyncLifecycleNotification("com.apple.itunes-mobdev.syncLockRequest")
        postSyncLifecycleNotification("com.apple.itunes-mobdev.syncDidStart")
        Logger.shared.log("[MusicKill] Posted sync-lifecycle notifications")
    }

    func announceSyncFinishedToMusicApp() {
        postSyncLifecycleNotification("com.apple.itunes-mobdev.syncDidFinish")
    }

    @discardableResult
    func killMusicBeforeOperation() -> Bool {
        guard killMusicBeforeInjectEnabled else { return true }

        quiesceMusicAppForSync()

        guard !musicKillPopupSuppressed else { return true }

        let semaphore = DispatchSemaphore(value: 0)
        var proceed = false
        DispatchQueue.main.async {
            self.musicKillConfirmation = MusicKillConfirmationRequest { answer, dontShowAgain in
                if dontShowAgain {
                    self.musicKillPopupSuppressed = true
                }
                proceed = answer
                semaphore.signal()
            }
        }
        semaphore.wait()
        return proceed
    }
}
