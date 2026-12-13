import Foundation
import Darwin
import Combine
import UIKit
import CommonCrypto
import SQLite3

// MARK: - Connection
extension DeviceManager {
    func resetConnectionHandles() {
        if let oldProvider = provider {
            idevice_provider_free(oldProvider)
            provider = nil
        }
        if let oldHandshake = rpHandshake {
            rsd_handshake_free(oldHandshake)
            rpHandshake = nil
        }
        if let oldAdapter = rpAdapter {
            adapter_close(oldAdapter)
            adapter_free(oldAdapter)
            rpAdapter = nil
        }
    }

    func dialAfterMobileGate(forceReconnect: Bool, attempt: Int, completion: ((Bool) -> Void)?) {
        startHeartbeat(forceReconnect: attempt == 0 ? forceReconnect : true, userInitiated: true, mobileGateCleared: true) { [weak self] success in
            guard let self else { return }
            if success {
                MobileDataMode.shared.endGate()
                completion?(true)
                return
            }
            let links = NetworkLinks.current()
            let inAirplaneMode = !links.mobileData && !links.wifi
            if attempt < 7 && inAirplaneMode && MobileDataMode.shared.isAccepted {
                Logger.shared.log("[MobileData] Dial \(attempt + 1) failed, retrying")
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                    self.dialAfterMobileGate(forceReconnect: forceReconnect, attempt: attempt + 1, completion: completion)
                }
            } else {
                Logger.shared.log("[MobileData] Giving up after \(attempt + 1) dial(s)")
                MobileDataMode.shared.endGate()
                completion?(false)
            }
        }
    }

    func verifyTunnelAfterNetworkChange() {
        DispatchQueue.global(qos: .userInitiated).async {
            guard self.heartbeatReady && self.hasActiveTransport else { return }
            let reachable = self.canStillReachDevice()
            Logger.shared.log("[MobileData] Tunnel check after the network change: \(reachable ? "still open" : "closed")")
            guard !reachable else { return }
            DispatchQueue.main.async {
                self.heartbeatReady = false
                self.connectionStatus = "Connection Lost"
            }
        }
    }

    var shouldKeepTunnel: Bool {
        heartbeatReady && hasActiveTransport && MobileDataMode.shared.isAccepted && !NetworkLinks.current().wifi
    }

    func connectForUserAction(completion: @escaping (Bool) -> Void) {
        if heartbeatReady && hasActiveTransport {
            completion(true)
            return
        }
        // For hotd0g mode, call startHeartbeat which now handles it
        startHeartbeat(forceReconnect: true, userInitiated: true, completion: completion)
    }

    func canStillReachDevice() -> Bool {
        guard hasActiveTransport else { return false }
        var probeClient: HeartbeatClientHandle?
        let err = connectHeartbeatClient(&probeClient)
        guard err == IdeviceSuccess, let probeClient else {
            return false
        }
        heartbeat_client_free(probeClient)
        return true
    }

    func makeSocketAddress(port: UInt16) -> sockaddr_in {
        var addr = sockaddr_in()
        memset(&addr, 0, MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CFSwapInt16HostToBig(port)
        inet_pton(AF_INET, DEVICE_HOST, &addr.sin_addr)
        return addr
    }

    @discardableResult
    func connectHeartbeatClient(_ client: inout HeartbeatClientHandle?) -> IdeviceErrorCode {
        if requiresRPPairingTunnel, let rpAdapter, let rpHandshake {
            return heartbeat_connect_rsd(rpAdapter, rpHandshake, &client)
        }
        return heartbeat_connect(provider, &client)
    }

    @discardableResult
    func connectLockdownClient(_ client: inout LockdowndClientHandle?) -> IdeviceErrorCode {
        if requiresRPPairingTunnel, let rpAdapter, let rpHandshake {
            return lockdownd_connect_rsd(rpAdapter, rpHandshake, &client)
        }
        return lockdownd_connect(provider, &client)
    }

    @discardableResult
    func connectNotificationProxyClient(_ client: inout NotificationProxyClientHandle?) -> IdeviceErrorCode {
        if requiresRPPairingTunnel, let rpAdapter, let rpHandshake {
            return notification_proxy_connect_rsd(rpAdapter, rpHandshake, &client)
        }
        return notification_proxy_connect(provider, &client)
    }

    @discardableResult
    func connectAfcClient(_ client: inout AfcClientHandle?) -> IdeviceErrorCode {
        if requiresRPPairingTunnel, let rpAdapter, let rpHandshake {
            var lastError: IdeviceErrorCode = IdeviceSuccess
            for attempt in 0..<10 {
                lastError = afc_client_connect_rsd(rpAdapter, rpHandshake, &client)
                if lastError == IdeviceSuccess && client != nil {
                    return lastError
                }
                if attempt < 9 {
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            return lastError
        }
        return afc_client_connect(provider, &client)
    }

    func establishRPPairingTunnel() -> Bool {
        var rpPairingPtr: RpPairingFileHandle?
        let readErr = rp_pairing_file_read(rpPairingFile.path, &rpPairingPtr)
        guard readErr == IdeviceSuccess, let rpPairingHandle = rpPairingPtr else {
            self.logOnce("[DeviceManager] ERROR: Failed to read RPPairing file. Err: \(String(describing: readErr))", key: "connection_status")
            return false
        }
        defer { rp_pairing_file_free(rpPairingHandle) }

        Logger.shared.log("[Pairing] Tunnel attempt, network: \(NetworkPathInfo.summary())")
        let lookupStart = Date()
        let discoveredPort = RemotePairingDiscovery.resolvePort()
        let lookupMs = Int(Date().timeIntervalSince(lookupStart) * 1000)
        Logger.shared.log("[Pairing] Port lookup: \(discoveredPort.map(String.init) ?? "none, using default \(RP_PAIRING_PORT)") (\(lookupMs) ms)")
        let resolvedPort = discoveredPort ?? RP_PAIRING_PORT
        if resolvedPort != RP_PAIRING_PORT {
            self.logOnce("[DeviceManager] RPPairing service resolved to port \(resolvedPort) via Bonjour (default \(RP_PAIRING_PORT))", key: "connection_status")
        }

        var addr = makeSocketAddress(port: resolvedPort)
        let addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let tunnelErr = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                tunnel_create_rppairing(
                    sockaddrPointer,
                    addrLen,
                    "Music-Provider",
                    rpPairingHandle,
                    nil,
                    nil,
                    &rpAdapter,
                    &rpHandshake
                )
            }
        }

        guard tunnelErr == nil, rpAdapter != nil, rpHandshake != nil else {
            if let err = tunnelErr {
                let msg = err.pointee.message != nil ? String(cString: err.pointee.message!) : "No message"
                Logger.shared.log("[Pairing] Tunnel failed: code \(err.pointee.code), sub \(err.pointee.sub_code), \(msg)")
                self.logOnce("[DeviceManager] ERROR: RPPairing tunnel failed. Code: \(err.pointee.code), SubCode: \(err.pointee.sub_code), Msg: \(msg)", key: "connection_status")
                idevice_error_free(err)
            } else {
                self.logOnce("[DeviceManager] ERROR: RPPairing tunnel failed (nil error pointer but adapter/handshake nil)", key: "connection_status")
            }
            resetConnectionHandles()
            return false
        }

        self.logOnce("[DeviceManager] RPPairing tunnel established via \(DEVICE_HOST):\(resolvedPort)", key: "connection_status")
        return true
    }

    func startHeartbeat(forceReconnect: Bool = false, userInitiated: Bool = false, mobileGateCleared: Bool = false, completion: ((Bool) -> Void)? = nil) {
        // In hotd0g mode, the sandbox escape replaces the heartbeat entirely
        if case .hotd0g = transportMode {
            if Hotd0gService.shared.isConnected {
                DispatchQueue.main.async {
                    self.connectionStatus = "Connected"
                    self.heartbeatReady = true
                }
                completion?(true)
                return
            }
            // Not connected yet — try loading carrier and granting
            DispatchQueue.global(qos: .userInitiated).async {
                if Hotd0gService.shared.hasCarrier {
                    Hotd0gService.shared.loadCarrier()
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
                        }
                        completion?(false)
                    }
                } else {
                    DispatchQueue.main.async {
                        self.connectionStatus = "No carrier — go to Settings to set up Sandbox Escape"
                    }
                    completion?(false)
                }
            }
            return
        }

        if !forceReconnect {
            if connectionStatus == "Connecting..." {
                completion?(false)
                return
            }
            let timeSinceLastAttempt = Date().timeIntervalSince(lastHeartbeatAttemptStartedAt)
            if connectionStatus != "Connecting..." && !heartbeatReady {
                guard timeSinceLastAttempt >= 10.0 else {
                    completion?(false)
                    return
                }
            }
        }

        if !mobileGateCleared {
            if MobileDataMode.shared.isBusy {
                completion?(false)
                return
            }
            if userInitiated && !(heartbeatReady && hasActiveTransport) && MobileDataMode.shared.needsGate() {
                MobileDataMode.shared.gate { [weak self] proceed in
                    guard let self else { return }
                    if proceed {
                        self.dialAfterMobileGate(forceReconnect: forceReconnect, attempt: 0, completion: completion)
                    } else {
                        MobileDataMode.shared.endGate()
                        DispatchQueue.main.async {
                            if !self.heartbeatReady && self.connectionStatus != "Connecting..." {
                                self.connectionStatus = "Waiting..."
                            }
                        }
                        completion?(false)
                    }
                }
                return
            }
        }

        if !userInitiated && !mobileGateCleared && !(heartbeatReady && hasActiveTransport) && NetworkLinks.current().mobileDataOnly {
            logOnce("[MobileData] Automatic connect skipped on mobile data, waiting for the user", key: "mobile_auto_skip")
            DispatchQueue.main.async {
                if self.connectionStatus != "Connecting..." {
                    self.connectionStatus = "Waiting..."
                }
            }
            completion?(false)
            return
        }

        reconnectCoordinationLock.lock()
        if isReconnecting {
            if let completion {
                pendingReconnectCompletions.append(completion)
            }
            reconnectCoordinationLock.unlock()
            return
        }
        isReconnecting = true
        reconnectCoordinationLock.unlock()

        func finish(_ success: Bool) {
            reconnectCoordinationLock.lock()
            isReconnecting = false
            let waiters = pendingReconnectCompletions
            pendingReconnectCompletions = []
            reconnectCoordinationLock.unlock()
            completion?(success)
            for waiter in waiters {
                waiter(success)
            }
        }

        heartbeatSessionID &+= 1
        refreshExpectedPairingFileState()
        guard hasValidExpectedPairingFile else {
            let message = "Invalid \(expectedPairingFileTitle)"
            Logger.shared.log("[DeviceManager] \(message). Import the correct file before connecting.")
            DispatchQueue.main.async {
                self.connectionStatus = message
                self.heartbeatReady = false
                finish(false)
            }
            return
        }

        if !forceReconnect && heartbeatReady && hasActiveTransport && canStillReachDevice() {
            DispatchQueue.main.async {
                finish(true)
            }
            return
        }

        lastHeartbeatAttemptStartedAt = Date()
        if Thread.isMainThread {
            self.connectionStatus = "Connecting..."
            self.heartbeatReady = false
        } else {
            DispatchQueue.main.async {
                self.connectionStatus = "Connecting..."
                self.heartbeatReady = false
            }
        }

        resetConnectionHandles()


        heartbeatThread = Thread {
            let sessionID = self.heartbeatSessionID
            let outcomeLock = NSLock()
            var outcomeReported = false
            let outcomeSemaphore = DispatchSemaphore(value: 0)

            func reportOutcome(success: Bool) {
                outcomeLock.lock()
                let alreadyReported = outcomeReported
                outcomeReported = true
                outcomeLock.unlock()
                guard !alreadyReported else { return }

                DispatchQueue.main.async {
                    guard sessionID == self.heartbeatSessionID else { return }
                    self.connectionStatus = success ? "Connection Lost" : "Connection Failed"
                    self.heartbeatReady = false
                }
            }

            self.establishHeartbeat { success in
                reportOutcome(success: success)
                outcomeSemaphore.signal()
            }

            if outcomeSemaphore.wait(timeout: .now() + self.heartbeatEstablishTimeout) == .timedOut {
                Logger.shared.log("[DeviceManager] Heartbeat establishment timed out after \(Int(self.heartbeatEstablishTimeout))s; treating as failed.")
                reportOutcome(success: false)
            }
        }
        heartbeatThread?.name = "HeartbeatThread"
        heartbeatThread?.start()

        let sessionIDForPoll = heartbeatSessionID
        DispatchQueue.global().async {
            let pollInterval: TimeInterval = 0.5
            let maxIterations = Int((self.heartbeatEstablishTimeout + 2) / pollInterval)
            for _ in 0..<maxIterations {
                if self.heartbeatReady && self.hasActiveTransport {
                    DispatchQueue.main.async { finish(true) }
                    return
                }
                guard sessionIDForPoll == self.heartbeatSessionID else {
                    DispatchQueue.main.async { finish(false) }
                    return
                }
                Thread.sleep(forTimeInterval: pollInterval)
            }
            DispatchQueue.main.async { finish(false) }
        }
    }

    func stopHeartbeat() {
        heartbeatSessionID &+= 1
        resetConnectionHandles()
        DispatchQueue.main.async {
            self.connectionStatus = "Disconnected"
            self.heartbeatReady = false
        }
    }

    func establishHeartbeat(_ completion: @escaping (Bool) -> Void) {
        let sessionID = heartbeatSessionID

        if requiresRPPairingTunnel {
            guard establishRPPairingTunnel() else {
                completion(false)
                return
            }
        } else {
            var addr = makeSocketAddress(port: UInt16(LOCKDOWN_PORT))

            var pairingPtr: IdevicePairingFile?
            let pairingErr = idevice_pairing_file_read(regularPairingFile.path, &pairingPtr)
            guard pairingErr == IdeviceSuccess, pairingPtr != nil else {
                self.logOnce("[DeviceManager] ERROR: Failed to read pairing file. Err: \(String(describing: pairingErr))", key: "connection_status")
                completion(false)
                return
            }

            let providerErr = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    idevice_tcp_provider_new(sockaddrPointer, pairingPtr, "Music-Provider", &provider)
                }
            }

            if provider == nil {
                self.logOnce("[DeviceManager] ERROR: Provider is nil. Err: \(String(describing: providerErr))", key: "connection_status")
                completion(false)
                return
            }
        }

        var hbClient: HeartbeatClientHandle?
        let err = connectHeartbeatClient(&hbClient)

        guard err == IdeviceSuccess && hbClient != nil else {
            self.logOnce("[DeviceManager] ERROR: Heartbeat connection failed", key: "connection_status")
            resetConnectionHandles()
            completion(false)
            return
        }

        self.logOnce("[DeviceManager] Heartbeat connected successfully!", key: "connection_status")

        DispatchQueue.main.async {
            self.connectionStatus = "Connected"
            self.heartbeatReady = true
        }

        runHeartbeatMonitorLoop(sessionID: sessionID, initialClient: hbClient)

        if sessionID == heartbeatSessionID {
            resetConnectionHandles()
            completion(true)
        }
    }

    func runHeartbeatMonitorLoop(sessionID: UInt64, initialClient: HeartbeatClientHandle?) {
        var client = initialClient
        var consecutivePoloFailures = 0
        var marcoInterval: UInt64 = 10

        while !Thread.current.isCancelled && sessionID == heartbeatSessionID {
            var newInterval: UInt64 = 0
            let marcoErr = heartbeat_get_marco(client, marcoInterval, &newInterval)

            guard marcoErr == IdeviceSuccess else {
                Thread.sleep(forTimeInterval: 1)
                continue
            }

            if newInterval > 0 {
                marcoInterval = newInterval
            }

            let poloErr = heartbeat_send_polo(client)
            if poloErr == IdeviceSuccess {
                consecutivePoloFailures = 0
                DispatchQueue.main.async {
                    guard sessionID == self.heartbeatSessionID else { return }
                    if !self.heartbeatReady {
                        self.heartbeatReady = true
                        self.connectionStatus = "Connected"
                    }
                }
            } else {
                consecutivePoloFailures += 1
                Logger.shared.log("[DeviceManager] Heartbeat polo failed (\(consecutivePoloFailures)).")

                if consecutivePoloFailures >= 3 {
                    Logger.shared.log("[DeviceManager] Heartbeat unresponsive; reconnecting the heartbeat client without touching the rest of the transport.")
                    heartbeat_client_free(client)

                    var freshClient: HeartbeatClientHandle?
                    let reconnectErr = connectHeartbeatClient(&freshClient)
                    guard reconnectErr == IdeviceSuccess, freshClient != nil else {
                        Logger.shared.log("[DeviceManager] Could not re-establish heartbeat on the existing transport; treating the transport as lost.")
                        return
                    }

                    Logger.shared.log("[DeviceManager] Heartbeat client re-established; transport left untouched.")
                    client = freshClient
                    consecutivePoloFailures = 0
                    marcoInterval = 10
                }
            }
        }

        heartbeat_client_free(client)
    }

    

    
    func sendSyncFinishedNotification() {
        var lockdownd: LockdowndClientHandle?
        let err = connectLockdownClient(&lockdownd)
        
        if err == IdeviceSuccess {
            var port: UInt16 = 0
            var ssl: Bool = false
            _ = lockdownd_start_service(lockdownd, "com.apple.mobile.notification_proxy", &port, &ssl)
            lockdownd_client_free(lockdownd)
        }
    }

    func postRingtoneRefreshNotifications() {
        var npClient: NotificationProxyClientHandle?
        let npErr = connectNotificationProxyClient(&npClient)
        guard npErr == IdeviceSuccess, let npClient else {
            Logger.shared.log("[RingtoneNotify] Failed to connect notification_proxy")
            return
        }
        defer { notification_proxy_client_free(npClient) }

        let notifications = [
            "com.apple.itunes-mobdev.syncWillStart",
            "com.apple.itunes-mobdev.syncLockRequest",
            "com.apple.itunes-mobdev.syncDidStart",
            "com.apple.itunes-mobdev.syncDidFinish"
        ]

        for name in notifications {
            let result = name.withCString { cName in
                notification_proxy_post(npClient, cName)
            }
            if result == IdeviceSuccess {
                Logger.shared.log("[RingtoneNotify] Posted \(name)")
            } else {
                Logger.shared.log("[RingtoneNotify] Failed posting \(name)")
            }
        }
    }
}
