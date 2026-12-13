import SwiftUI
import Combine
import UniformTypeIdentifiers

// MARK: - Connection
extension SettingsView {
    var isPairedOnDevice: Bool {
        pairingMethodRaw == "onDevice" && manager.hasValidExpectedPairingFile
    }

    var isPairedWithFile: Bool {
        pairingMethodRaw != "onDevice" && manager.hasValidExpectedPairingFile
    }

    var connectionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("CONNECTION")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {

                if OnDevicePairing.isSupported {
                    if isPairedOnDevice {
                        HStack {
                            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                                .font(.body)
                                .foregroundColor(.primary)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("iPhone Paired")
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Text("Paired on this iPhone")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, 16)
                    } else if !isPairedWithFile {
                        Button {
                            showingOnDevicePairing = true
                        } label: {
                            HStack {
                                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                                    .font(.body)
                                    .foregroundColor(.primary)
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Pair This iPhone")
                                        .font(.body)
                                        .foregroundColor(.primary)
                                    Text("No computer needed")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(Color(.systemGray3))
                            }
                            .padding(.vertical, 14)
                            .padding(.horizontal, 16)
                        }
                    }

                }

                if OnDevicePairing.isSupported && (isPairedOnDevice || !isPairedWithFile) {
                    Divider().padding(.leading, 56)
                }

                // Sandbox escape — always available, no user setup needed
                HStack {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.body)
                        .foregroundColor(.primary)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sandbox Escape")
                            .font(.body)
                            .foregroundColor(.primary)
                        Text(Hotd0gService.shared.isConnected ? "Active — no VPN needed" : "Auto-activates on connect")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    if Hotd0gService.shared.isConnected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)

                if musicKillPopupSuppressed {
                    Divider().padding(.leading, 56)

                    Toggle(isOn: Binding(
                        get: { !musicKillPopupSuppressed },
                        set: { musicKillPopupSuppressed = !$0 }
                    )) {
                        HStack {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.body)
                                .foregroundColor(.primary)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Confirm Before Injecting")
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Text("You turned this off from the popup — switch it back on here")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                }
            }
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.systemGray5), lineWidth: 1)
            )
        }
    }

    var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SHORTCUTS")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {
                Link(destination: URL(string: "https://www.icloud.com/shortcuts/49de36f87bf44b21a38056d3c33e41fe")!) {
                    HStack {
                        Image(systemName: "bolt.fill")
                            .font(.body)
                            .foregroundColor(.purple)
                            .frame(width: 28)

                        Text("Add ByeTunes Shortcut")
                            .font(.body)
                            .foregroundColor(.primary)

                        Spacer()

                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                            .foregroundColor(Color(.systemGray3))
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                }
            }
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.systemGray5), lineWidth: 1)
            )
        }
    }
}
