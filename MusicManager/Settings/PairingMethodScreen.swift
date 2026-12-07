import SwiftUI
import UniformTypeIdentifiers

struct PairingMethodScreen: View {
    @ObservedObject var manager: DeviceManager
    @AppStorage("pairingMethod") private var methodRaw = "file"
    @State private var showingOnDevicePairing = false
    @State private var showingPicker = false
    @State private var message = ""

    private var pairedOnDevice: Bool {
        methodRaw == "onDevice" && manager.hasValidExpectedPairingFile
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pairing Method")
                            .font(.title2.weight(.bold))
                        Text("Currently using: \(pairedOnDevice ? "Pair This iPhone" : "Pairing File"). Switching replaces your saved pairing and reconnects.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if OnDevicePairing.isSupported {
                        methodCard(
                            title: "Pair This iPhone",
                            icon: "iphone.gen3.radiowaves.left.and.right",
                            isCurrent: pairedOnDevice,
                            summary: "Pairs this iPhone with itself. No computer needed. Requires iOS 27 or later.",
                            buttonTitle: "Switch to Pair This iPhone",
                            currentButtonTitle: nil,
                            action: { showingOnDevicePairing = true }
                        )
                    }

                    methodCard(
                        title: "Pairing File",
                        icon: "doc.fill",
                        isCurrent: !pairedOnDevice,
                        summary: "Uses a pairing file made on a computer. Works on any iOS version.",
                        buttonTitle: "Switch to Pairing File",
                        currentButtonTitle: "Replace \(manager.expectedPairingFileTitle)",
                        action: { showingPicker = true }
                    )

                    if !message.isEmpty {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .navigationTitle("Pairing Method")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingOnDevicePairing) {
            OnDevicePairingSheet()
        }
        .sheet(isPresented: $showingPicker) {
            DocumentPicker(types: [.data, .xml, .propertyList, .item]) { url in
                importFile(url)
            }
        }
    }

    private func importFile(_ url: URL?) {
        guard let url else { return }
        do {
            try manager.importPairingFile(from: url)
            message = "\(manager.expectedPairingFileTitle) imported."
            manager.startHeartbeat(forceReconnect: true, userInitiated: true)
        } catch {
            message = error.localizedDescription
        }
    }

    private func methodCard(
        title: String,
        icon: String,
        isCurrent: Bool,
        summary: String,
        buttonTitle: String,
        currentButtonTitle: String?,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundColor(.accentColor)
                    .frame(width: 26)
                Text(title)
                    .font(.headline)
                Spacer()
                if isCurrent {
                    Text("Current")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.green)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.green.opacity(0.14)))
                }
            }

            Text(summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !isCurrent || currentButtonTitle != nil {
                Button(action: action) {
                    Text(isCurrent ? (currentButtonTitle ?? buttonTitle) : buttonTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.accentColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(isCurrent ? Color.accentColor : Color(.systemGray5), lineWidth: isCurrent ? 1.5 : 1)
        )
    }
}
