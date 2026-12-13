import SwiftUI

private struct DeviceConnectionGate: ViewModifier {
    @ObservedObject private var manager = DeviceManager.shared

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !(manager.heartbeatReady && manager.hasActiveTransport) else { return }
                manager.connectForUserAction { _ in }
            }
    }
}

extension View {
    func requiresDeviceConnection() -> some View {
        modifier(DeviceConnectionGate())
    }
}
