import Foundation
import Darwin
import Combine
import UIKit

// MARK: - Connection
extension DeviceManager {
    func connectForUserAction(completion: @escaping (Bool) -> Void) {
        if heartbeatReady && hasActiveTransport {
            completion(true)
            return
        }
        startHeartbeat(forceReconnect: true, userInitiated: true, completion: completion)
    }

    func startHeartbeat(forceReconnect: Bool = false, userInitiated: Bool = false, completion: ((Bool) -> Void)? = nil) {
        if !forceReconnect && Hotd0gService.shared.isConnected {
            DispatchQueue.main.async {
                self.connectionStatus = "Connected"
                self.heartbeatReady = true
            }
            completion?(true)
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            Hotd0gService.shared.ensureCarrier()
            do {
                try Hotd0gService.shared.grantITunesControl()
                DispatchQueue.main.async {
                    self.connectionStatus = "Connected"
                    self.heartbeatReady = true
                }
                completion?(true)
            } catch {
                Logger.shared.log("[DeviceManager] hotd0g escape failed: \(error)")
                DispatchQueue.main.async {
                    self.connectionStatus = "Escape failed"
                    if case Hotd0gError.missingSiriEntitlement = error {
                        self.entitlementAlertMessage = error.localizedDescription
                    }
                }
                completion?(false)
            }
        }
    }

    func stopHeartbeat() {
        DispatchQueue.main.async {
            self.connectionStatus = "Disconnected"
            self.heartbeatReady = false
        }
    }

    func sendSyncFinishedNotification() {
        announceSyncFinishedToMusicApp()
    }

    func postRingtoneRefreshNotifications() {
        quiesceMusicAppForSync()
        announceSyncFinishedToMusicApp()
    }
}
