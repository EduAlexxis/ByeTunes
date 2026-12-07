import Foundation
import Darwin
import AVFoundation
import Combine

// MARK: - OnDevicePairing
@MainActor
final class OnDevicePairing: NSObject, ObservableObject {
    static let shared = OnDevicePairing()

    enum Phase: Equatable {
        case idle
        case waiting
        case pin(String)
        case paired
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    static var isSupported: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    private let hostName = "ByeTunes"
    private let hostModel = "Mac17,7"
    private var service: NetService?
    private var listenerFD: Int32 = -1
    private var cancelled = false
    private let keepAlive = SilentAudioKeepAlive()

    var isRunning: Bool {
        switch phase {
        case .waiting, .pin: return true
        default: return false
        }
    }

    func start() {
        guard Self.isSupported, !isRunning else { return }
        cancelled = false
        phase = .waiting
        Logger.shared.log("[OnDevicePairing] Starting")
        keepAlive.start()
        PairingPictureInPicture.shared.start()
        DeviceManager.shared.pauseAutoReconnect = true

        let name = hostName
        let model = hostModel
        let ctx = Unmanaged.passRetained(self).toOpaque()
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Self.runHost(name: name, model: model, ctx: ctx)
            Unmanaged<OnDevicePairing>.fromOpaque(ctx).release()
            DispatchQueue.main.async {
                Task { @MainActor in
                    OnDevicePairing.shared.finish(outcome)
                }
            }
        }
    }

    func cancel() {
        guard isRunning else { return }
        Logger.shared.log("[OnDevicePairing] Cancelled")
        cancelled = true
        closeListener()
        stopAdvertising()
        keepAlive.stop()
        PairingPictureInPicture.shared.stop()
        DeviceManager.shared.pauseAutoReconnect = false
        phase = .idle
    }

    func dismiss() {
        if isRunning { cancel() }
        phase = .idle
    }

    private enum Outcome {
        case success(URL)
        case failure(String)
    }

    private func finish(_ outcome: Outcome) {
        stopAdvertising()
        closeListener()
        keepAlive.stop()
        DeviceManager.shared.pauseAutoReconnect = false
        guard !cancelled else {
            PairingPictureInPicture.shared.stop()
            return
        }
        switch outcome {
        case .success(let url):
            do {
                try DeviceManager.shared.importPairingFile(from: url)
                try? FileManager.default.removeItem(at: url)
                UserDefaults.standard.set("onDevice", forKey: "pairingMethod")
                Logger.shared.log("[OnDevicePairing] Pairing file saved")
                phase = .paired
                PairingPictureInPicture.shared.finish(paired: true)
                DeviceManager.shared.startHeartbeat(forceReconnect: true, userInitiated: true) { _ in
                    MobileDataMode.shared.actionFinished()
                }
            } catch {
                Logger.shared.log("[OnDevicePairing] Import failed: \(error.localizedDescription)")
                phase = .failed(error.localizedDescription)
                PairingPictureInPicture.shared.finish(paired: false)
            }
        case .failure(let message):
            Logger.shared.log("[OnDevicePairing] Failed: \(message)")
            phase = .failed(message)
            PairingPictureInPicture.shared.finish(paired: false)
        }
    }

    private func closeListener() {
        if listenerFD >= 0 {
            shutdown(listenerFD, SHUT_RDWR)
            close(listenerFD)
            listenerFD = -1
        }
    }

    private func stopAdvertising() {
        service?.stop()
        service = nil
    }

    private func advertise(id: String, port: Int32, txt: [String: Data]) {
        guard !cancelled else { return }
        stopAdvertising()
        Logger.shared.log("[OnDevicePairing] Advertising \(id) on port \(port)")
        let service = NetService(domain: "", type: "_remotepairing-pairable-host._tcp.", name: id, port: port)
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        self.service = service
    }

    private func show(pin: String) {
        guard !cancelled else { return }
        Logger.shared.log("[OnDevicePairing] Device asked for a PIN")
        phase = .pin(pin)
        PairingPictureInPicture.shared.pin = pin
    }

    private func setListener(_ fd: Int32) {
        listenerFD = fd
    }

    private nonisolated static func ffiMessage(_ error: UnsafeMutablePointer<IdeviceFfiError>) -> String {
        let text = error.pointee.message.map { String(cString: $0) } ?? "Unknown error"
        idevice_error_free(error)
        return text
    }

    private nonisolated static func runHost(name: String, model: String, ctx: UnsafeMutableRawPointer) -> Outcome {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure("Could not open a network socket.") }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 1) == 0 else {
            close(fd)
            return .failure("Could not listen for the device.")
        }
        var bound4 = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound4) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        let port = Int32(UInt16(bigEndian: bound4.sin_port))

        let owner = Unmanaged<OnDevicePairing>.fromOpaque(ctx).takeUnretainedValue()
        DispatchQueue.main.sync { owner.setListener(fd) }

        var handle: OpaquePointer?
        var serviceID: UnsafeMutablePointer<CChar>?
        var txtData: UnsafeMutablePointer<UInt8>?
        var txtLen: UInt = 0
        var irk = [UInt8](repeating: 0, count: 16)

        let prepareError = name.withCString { nameC in
            model.withCString { modelC in
                pairable_host_prepare(nameC, modelC, false, &handle, &serviceID, &txtData, &txtLen, &irk)
            }
        }
        if let prepareError {
            close(fd)
            return .failure(ffiMessage(prepareError))
        }
        defer { pairable_host_free(handle) }

        var txt: [String: Data] = [:]
        if let txtData {
            let data = Data(bytes: txtData, count: Int(txtLen))
            if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                for (key, value) in plist {
                    if let string = value as? String { txt[key] = Data(string.utf8) }
                    else if let raw = value as? Data { txt[key] = raw }
                }
            }
            idevice_data_free(txtData, txtLen)
        }
        let id = serviceID.map { String(cString: $0) } ?? name
        if let serviceID { idevice_string_free(serviceID) }

        DispatchQueue.main.async { owner.advertise(id: id, port: port, txt: txt) }

        var client: Int32 = -1
        while client < 0 {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 500)
            let stopped = DispatchQueue.main.sync { owner.cancelled }
            if stopped { return .failure("Cancelled") }
            if ready < 0 && errno != EINTR { return .failure("The pairing listener stopped.") }
            if ready > 0 {
                client = accept(fd, nil, nil)
            }
        }
        defer { close(client) }
        Logger.shared.log("[OnDevicePairing] Device connected")

        var peer: UnsafeMutablePointer<RpPairingPeerDeviceC>?
        var file: OpaquePointer?
        let pinCallback: PairableHostPinCb = { pin, context in
            guard let pin, let context else { return }
            let value = String(cString: pin)
            let owner = Unmanaged<OnDevicePairing>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { owner.show(pin: value) }
        }
        let acceptError = pairable_host_accept_fd(handle, client, pinCallback, ctx, &peer, &file)
        if let acceptError {
            return .failure(ffiMessage(acceptError))
        }
        if let peer { rppairing_peer_device_free(peer) }
        guard let file else { return .failure("The device did not return a pairing file.") }
        defer { rp_pairing_file_free(file) }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ondevice-\(UUID().uuidString).plist")
        if let writeError = url.path.withCString({ rp_pairing_file_write(file, $0) }) {
            return .failure(ffiMessage(writeError))
        }
        return .success(url)
    }
}

// MARK: - SilentAudioKeepAlive
private final class SilentAudioKeepAlive {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?

    func start() {
        guard engine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            engine.connect(player, to: engine.mainMixerNode, format: format)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
            buffer.frameLength = 44100
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            self.engine = engine
            self.player = player
            Logger.shared.log("[OnDevicePairing] Keep-alive started")
        } catch {
            Logger.shared.log("[OnDevicePairing] Keep-alive failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
