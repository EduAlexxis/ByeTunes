import SwiftUI
import Combine
import UIKit

final class MobileDataMode: ObservableObject {
    static let shared = MobileDataMode()

    enum Prompt: Equatable {
        case offer
        case airplaneOn(again: Bool)
        case connecting
        case airplaneOff
    }

    enum Waiting: Equatable {
        case airplaneMode
        case localDevVPN
    }

    @Published private(set) var prompt: Prompt?
    @Published private(set) var waiting: Waiting?

    private let lock = NSLock()
    private var gating = false
    private var declined = false
    private var accepted = false
    private var openedBefore = false
    private var offerAnswer: Bool?
    private var cancelRequested = false
    private var monitor: Task<Void, Never>?
    private var awaitingActionEnd = false
    private var onlineWatch: Task<Void, Never>?
    private let overlay = MobileDataOverlay()

    private init() {}

    var acknowledged: Bool {
        UserDefaults.standard.bool(forKey: "mobileDataAcknowledged")
    }

    func acknowledge() {
        UserDefaults.standard.set(true, forKey: "mobileDataAcknowledged")
        Logger.shared.log("[MobileData] Acknowledged, using the banner from now on")
        Task { @MainActor in
            self.overlay.update(shown: self.prompt != nil, compact: true)
        }
    }

    var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return gating
    }

    var isAccepted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return accepted
    }

    func keepAirplaneOn() {
        Task { @MainActor in
            Logger.shared.log("[MobileData] Keeping Airplane Mode on for more actions")
            self.monitor?.cancel()
            self.setPrompt(nil)
        }
    }

    func needsGate() -> Bool {
        lock.lock()
        let skip = declined
        lock.unlock()
        guard !skip else { return false }
        return NetworkLinks.current().mobileDataOnly
    }

    func gate(proceed: @escaping (Bool) -> Void) {
        lock.lock()
        guard !gating else {
            lock.unlock()
            proceed(false)
            return
        }
        gating = true
        lock.unlock()
        Task { @MainActor in
            let go = await self.runGate()
            proceed(go)
        }
    }

    func endGate() {
        lock.lock()
        gating = false
        lock.unlock()
    }

    func answerOffer(_ yes: Bool) {
        offerAnswer = yes
    }

    func cancel() {
        switch prompt {
        case .connecting?, .airplaneOff?:
            monitor?.cancel()
            setPrompt(nil)
        default:
            cancelRequested = true
        }
    }

    @MainActor
    private func runGate() async -> Bool {
        monitor?.cancel()
        cancelRequested = false
        if !accepted && acknowledged {
            lock.lock()
            accepted = true
            lock.unlock()
        }
        if !accepted {
            Logger.shared.log("[MobileData] Offered (\(NetworkLinks.current().summary))")
            offerAnswer = nil
            setPrompt(.offer)
            while offerAnswer == nil && !cancelRequested {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            let answer = offerAnswer
            setPrompt(nil)
            guard let yes = answer else {
                cancelRequested = false
                Logger.shared.log("[MobileData] Offer closed, nothing remembered")
                return false
            }
            guard yes else {
                lock.lock()
                declined = true
                lock.unlock()
                Logger.shared.log("[MobileData] Declined, using the normal connection")
                return true
            }
            lock.lock()
            accepted = true
            lock.unlock()
            Logger.shared.log("[MobileData] Accepted")
        }

        let started = Date()
        let sessions = UserDefaults.standard.integer(forKey: "mobileDataSessions") + 1
        UserDefaults.standard.set(sessions, forKey: "mobileDataSessions")
        Logger.shared.log("[MobileData] Asking for Airplane Mode (session \(sessions))")
        setPrompt(.airplaneOn(again: openedBefore))
        let deviceHost = DEVICE_HOST
        while true {
            if cancelRequested {
                cancelRequested = false
                Logger.shared.log("[MobileData] Cancelled from the popup")
                setPrompt(nil)
                return false
            }
            let links = NetworkLinks.current()
            if links.wifi {
                Logger.shared.log("[MobileData] Wi-Fi came on, connecting the usual way")
                setPrompt(nil)
                return true
            }
            if !links.mobileData {
                if NetworkLinks.loopbackTunnelUp(deviceHost: deviceHost) {
                    Logger.shared.log(String(format: "[MobileData] Airplane Mode is on after %.1f s (%@), dialing the tunnel", Date().timeIntervalSince(started), links.summary))
                    break
                }
                setWaiting(.localDevVPN)
            } else {
                setWaiting(.airplaneMode)
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }

        openedBefore = true
        setPrompt(.connecting)
        startMonitor()
        return true
    }

    @MainActor
    private func startMonitor() {
        monitor?.cancel()
        monitor = Task { @MainActor in
            let started = Date()
            var loggedConnected = false
            while !Task.isCancelled && Date().timeIntervalSince(started) < 180 {
                let links = NetworkLinks.current()
                let connected = DeviceManager.shared.heartbeatReady && DeviceManager.shared.hasActiveTransport
                if connected && !loggedConnected {
                    loggedConnected = true
                    Logger.shared.log("[MobileData] Tunnel is connected (\(links.summary))")
                }
                if links.mobileData || links.wifi {
                    if loggedConnected {
                        Logger.shared.log("[MobileData] Online again (\(links.summary)), connected=\(connected)")
                    }
                    setPrompt(nil)
                    return
                }
                if connected {
                    awaitingActionEnd = true
                    setPrompt(nil)
                    startOnlineWatch()
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            setPrompt(nil)
        }
    }

    @MainActor
    private func startOnlineWatch() {
        onlineWatch?.cancel()
        onlineWatch = Task { @MainActor in
            let started = Date()
            while !Task.isCancelled && Date().timeIntervalSince(started) < 3600 {
                let links = NetworkLinks.current()
                if links.mobileData || links.wifi {
                    Logger.shared.log("[MobileData] Network is back (\(links.summary)), checking the tunnel")
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    DeviceManager.shared.verifyTunnelAfterNetworkChange()
                    try? await Task.sleep(nanoseconds: 4_500_000_000)
                    DeviceManager.shared.verifyTunnelAfterNetworkChange()
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func actionFinished() {
        Task { @MainActor in
            guard self.awaitingActionEnd else { return }
            self.awaitingActionEnd = false
            let links = NetworkLinks.current()
            guard !links.mobileData && !links.wifi else { return }
            Logger.shared.log("[MobileData] Action finished, asking to turn Airplane Mode off")
            self.setPrompt(.airplaneOff)
            self.monitor?.cancel()
            self.monitor = Task { @MainActor in
                let started = Date()
                while !Task.isCancelled && Date().timeIntervalSince(started) < 300 {
                    let links = NetworkLinks.current()
                    if links.mobileData || links.wifi {
                        Logger.shared.log("[MobileData] Online again (\(links.summary))")
                        break
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                self.setPrompt(nil)
            }
        }
    }

    @MainActor
    private func setPrompt(_ new: Prompt?) {
        guard prompt != new else { return }
        prompt = new
        if new == nil { waiting = nil }
        overlay.update(shown: new != nil, compact: acknowledged)
    }

    @MainActor
    private func setWaiting(_ new: Waiting?) {
        guard waiting != new else { return }
        waiting = new
    }
}

@MainActor
private final class MobileDataOverlay {
    private var window: UIWindow?

    func update(shown: Bool, compact: Bool) {
        if shown {
            guard let window = window ?? makeWindow() else { return }
            window.frame = frame(compact: compact, in: window.windowScene)
            window.isHidden = false
        } else {
            window?.isHidden = true
        }
    }

    private func frame(compact: Bool, in scene: UIWindowScene?) -> CGRect {
        let bounds = scene?.screen.bounds ?? UIScreen.main.bounds
        guard compact else { return bounds }
        let top = scene?.windows.first(where: { $0.isKeyWindow })?.safeAreaInsets.top ?? 0
        let width = min(460, bounds.width - 32)
        return CGRect(x: (bounds.width - width) / 2, y: top + 8, width: width, height: 64)
    }

    private func makeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: MobileDataPopup())
        host.view.backgroundColor = .clear
        window.rootViewController = host
        self.window = window
        return window
    }
}

private struct MobileDataPopup: View {
    @ObservedObject private var mode = MobileDataMode.shared
    @AppStorage("mobileDataAcknowledged") private var acknowledged = false
    @AppStorage("mobileDataSessions") private var sessions = 0

    var body: some View {
        if acknowledged {
            if let prompt = mode.prompt {
                banner(for: prompt)
            }
        } else {
            ZStack {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                if let prompt = mode.prompt {
                    card(for: prompt)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: 460)
                }
            }
        }
    }

    private func banner(for prompt: MobileDataMode.Prompt) -> some View {
        HStack(spacing: 12) {
            if prompt == .connecting {
                ProgressView()
            } else {
                Image(systemName: bannerIcon(for: prompt))
                    .font(.title3)
                    .foregroundColor(.accentColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(bannerTitle(for: prompt))
                    .font(.subheadline.weight(.semibold))
                if let detail = bannerDetail(for: prompt) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if prompt == .airplaneOff {
                Button("Keep On") { mode.keepAirplaneOn() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundColor(.accentColor)
            }
            Button {
                mode.cancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color(.systemGray5)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.systemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color(.separator), lineWidth: 1))
    }

    private func bannerIcon(for prompt: MobileDataMode.Prompt) -> String {
        switch prompt {
        case .offer, .airplaneOff: return "antenna.radiowaves.left.and.right"
        case .airplaneOn, .connecting: return "airplane"
        }
    }

    private func bannerTitle(for prompt: MobileDataMode.Prompt) -> String {
        switch prompt {
        case .offer: return "Try Mobile Data Mode?"
        case .airplaneOn: return "Turn on Airplane Mode"
        case .connecting: return "Connecting in Airplane Mode"
        case .airplaneOff: return "Done. Turn off Airplane Mode"
        }
    }

    private func bannerDetail(for prompt: MobileDataMode.Prompt) -> String? {
        switch prompt {
        case .airplaneOn:
            guard let waiting = mode.waiting else { return "Leave Wi-Fi off and LocalDevVPN on" }
            return waiting == .airplaneMode ? "Waiting for Airplane Mode…" : "LocalDevVPN is not connected"
        case .connecting: return "Keep it on until this closes"
        case .airplaneOff: return "Or keep it on to do more"
        case .offer: return nil
        }
    }

    @ViewBuilder
    private func card(for prompt: MobileDataMode.Prompt) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: icon(for: prompt))
                    .font(.title3)
                    .foregroundColor(.accentColor)
                Text(title(for: prompt))
                    .font(.title3.weight(.bold))
                Spacer()
                Button {
                    mode.cancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundColor(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color(.systemGray5)))
                }
                .buttonStyle(.plain)
            }

            switch prompt {
            case .offer:
                Text("This iPhone is on mobile data, not Wi-Fi, and iOS doesn't accept new connections from LocalDevVPN then.")
                    .font(.subheadline)
                Text("Mobile Data Mode works around that with Airplane Mode: turn it on while ByeTunes connects and works with your phone, then off again when it says it is done.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Label("Wi-Fi is the stable way. To use it, turn on Wi-Fi and try again.", systemImage: "wifi")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Settings has a step by step guide: Using Mobile Data.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                VStack(spacing: 10) {
                    primaryButton("Try Mobile Data Mode", icon: "airplane") { mode.answerOffer(true) }
                    secondaryButton("Use Wi-Fi Instead", icon: "wifi") { mode.answerOffer(false) }
                }
            case .airplaneOn(let again):
                if again {
                    Text("The connection ByeTunes kept has closed, so it needs a new one.")
                        .font(.subheadline)
                }
                steps([
                    "Open Control Center: swipe down from the top-right corner of the screen.",
                    "Tap Airplane Mode to turn it on. Leave Wi-Fi off and LocalDevVPN connected.",
                    "Come back to ByeTunes. It connects by itself."
                ])
                waitingLine
                if sessions >= 2 {
                    Button {
                        mode.acknowledge()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle")
                                .foregroundColor(.accentColor)
                            Text("I understand how this works, don't show these popups again")
                                .font(.footnote)
                                .multilineTextAlignment(.leading)
                                .foregroundColor(.primary)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.systemGray6)))
                    }
                    .buttonStyle(.plain)
                }
                secondaryButton("Cancel", icon: nil) { mode.cancel() }
            case .connecting:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Keep Airplane Mode on while ByeTunes connects and works with your phone.")
                        .font(.subheadline)
                }
            case .airplaneOff:
                Text("ByeTunes is done. The connection stays open for what you do next.")
                    .font(.subheadline)
                steps([
                    "Open Control Center again.",
                    "Tap Airplane Mode to turn it off."
                ])
                VStack(spacing: 10) {
                    secondaryButton("Keep Airplane Mode On", icon: "airplane") { mode.keepAirplaneOn() }
                    Text("Keep it on to do more with your phone first. Turning it off closes the connection, and the next time you need it ByeTunes asks for Airplane Mode again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(.systemBackground)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color(.separator), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.25), radius: 24, x: 0, y: 8)
    }

    private func icon(for prompt: MobileDataMode.Prompt) -> String {
        switch prompt {
        case .offer, .airplaneOff: return "antenna.radiowaves.left.and.right"
        case .airplaneOn, .connecting: return "airplane"
        }
    }

    private func title(for prompt: MobileDataMode.Prompt) -> String {
        switch prompt {
        case .offer: return "Try Mobile Data Mode?"
        case .airplaneOn: return "Turn on Airplane Mode"
        case .connecting: return "Connecting in Airplane Mode"
        case .airplaneOff: return "Turn off Airplane Mode"
        }
    }

    private func steps(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.footnote.weight(.bold))
                        .foregroundColor(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor))
                    Text(text)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var waitingLine: some View {
        if let waiting = mode.waiting {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(waiting == .airplaneMode ? "Waiting for Airplane Mode…" : "Airplane Mode is on, but LocalDevVPN isn't connected. Open it and connect it again.")
                    .font(.footnote)
                    .foregroundStyle(waiting == .localDevVPN ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func primaryButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.body.weight(.semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor))
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let icon {
                    Label(title, systemImage: icon)
                } else {
                    Text(title)
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundColor(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.systemGray6)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color(.systemGray4), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct DeviceConnectionGate: ViewModifier {
    @ObservedObject private var manager = DeviceManager.shared

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !(manager.heartbeatReady && manager.hasActiveTransport) else { return }
                if case .hotd0g = manager.transportMode {
                    manager.connectForUserAction { _ in }
                    return
                }
                guard MobileDataMode.shared.needsGate() else { return }
                manager.connectForUserAction { _ in }
            }
            .onDisappear {
                MobileDataMode.shared.actionFinished()
            }
    }
}

extension View {
    func requiresDeviceConnection() -> some View {
        modifier(DeviceConnectionGate())
    }
}
