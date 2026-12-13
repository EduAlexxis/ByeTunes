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

                settingsLink(.pairingMethod) {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pairing Method")
                                .font(.body)
                                .foregroundColor(.primary)
                            Text(isPairedOnDevice ? "Pair This iPhone" : manager.expectedPairingFileTitle)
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

                Divider().padding(.leading, 56)

                HStack {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.body)
                        .foregroundColor(.primary)
                        .frame(width: 28)

                    Text("Status")
                        .font(.body)

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(manager.heartbeatReady ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(manager.connectionStatus)
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Button {
                            manager.startHeartbeat(forceReconnect: !manager.shouldKeepTunnel, userInitiated: true)
                        } label: {
                            Text("Refresh")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.accentColor)
                                .clipShape(Capsule())
                        }
                        .padding(.leading, 8)
                        .disabled(!manager.hasValidExpectedPairingFile)
                        .opacity(manager.hasValidExpectedPairingFile ? 1 : 0.55)
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)

                if Hotd0gService.shared.hasCarrier {
                    Divider().padding(.leading, 56)

                    HStack {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sandbox Escape")
                                .font(.body)
                                .foregroundColor(.primary)
                            Text(Hotd0gService.shared.isConnected ? "Active" : "Ready")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        if !Hotd0gService.shared.isConnected {
                            Button("Activate") {
                                DispatchQueue.global(qos: .userInitiated).async {
                                    Hotd0gService.shared.loadCarrier()
                                    do {
                                        try Hotd0gService.shared.grantITunesControl()
                                        DispatchQueue.main.async {
                                            manager.objectWillChange.send()
                                        }
                                    } catch {
                                        Logger.shared.log("[Settings] Escape failed: \(error)")
                                    }
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                        }
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                } else {
                    Divider().padding(.leading, 56)

                    Button {
                        pickCarrierBookmark()
                    } label: {
                        HStack {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.body)
                                .foregroundColor(.primary)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sandbox Escape")
                                    .font(.body)
                                    .foregroundColor(.primary)
                                Text("No VPN needed — pick a file to set up")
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
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.systemGray5), lineWidth: 1)
            )
        }
    }

    func pickCarrierBookmark() {
        let delegate = CarrierPickerDelegate()
        // Keep the delegate alive until the picker dismisses
        objc_setAssociatedObject(UIApplication.shared, "CarrierDelegate", delegate, .OBJC_ASSOCIATION_RETAIN)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .item], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = delegate
        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = windowScene.windows.first?.rootViewController {
            root.present(picker, animated: true)
        }
    }

    var mobileDataSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MOBILE DATA")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {
                settingsLink(.mobileDataHowTo) {
                    HStack {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Using Mobile Data")
                                .font(.body)
                                .foregroundColor(.primary)
                            Text("Connect to your phone without Wi-Fi")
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

// MARK: - Carrier Bookmark Picker

class CarrierPickerDelegate: NSObject, UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        _ = url.startAccessingSecurityScopedResource()
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: "blobswap_carrier_bm")
            bs_set_carrier(bookmark)
            Logger.shared.log("[Carrier] Saved carrier from \(url.lastPathComponent)")
        } catch {
            Logger.shared.log("[Carrier] Failed: \(error.localizedDescription)")
        }
        objc_setAssociatedObject(UIApplication.shared, "CarrierDelegate", nil, .OBJC_ASSOCIATION_RETAIN)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        objc_setAssociatedObject(UIApplication.shared, "CarrierDelegate", nil, .OBJC_ASSOCIATION_RETAIN)
    }
}
