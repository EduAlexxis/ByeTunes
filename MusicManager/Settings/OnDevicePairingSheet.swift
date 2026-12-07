import SwiftUI

struct OnDevicePairingSheet: View {
    @ObservedObject private var pairing = OnDevicePairing.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Your iPhone pairs with itself. ByeTunes pretends to be a computer, and iOS asks you to approve it in Settings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    statusCard

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.footnote.weight(.bold))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(Color.accentColor))
                                Text(text)
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 16)
                            if index < steps.count - 1 {
                                Divider().padding(.leading, 54)
                            }
                        }
                    }
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(.systemGray5), lineWidth: 1))

                    actionButton
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Pair This iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        pairing.dismiss()
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(pairing.isRunning)
        .onChange(of: pairing.phase) { phase in
            if phase == .paired {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    pairing.dismiss()
                    dismiss()
                }
            }
        }
    }

    private var steps: [String] {
        [
            "Tap Start Pairing below and leave ByeTunes open for a moment.",
            "Open Settings, then Privacy & Security, then Developer Mode.",
            "Tap Pair with ByeTunes.",
            "Come back here, or read the PIN on this screen, and type it into Settings.",
            "When ByeTunes says it is paired, you are done."
        ]
    }

    @ViewBuilder
    private var statusCard: some View {
        switch pairing.phase {
        case .idle:
            EmptyView()
        case .waiting:
            HStack(spacing: 12) {
                ProgressView()
                Text("Waiting for Settings to pair…")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)))
        case .pin(let pin):
            VStack(spacing: 6) {
                Text("Type this PIN in Settings")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(pin)
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .tracking(6)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)))
        case .paired:
            Label("Paired. Connecting…", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.green)
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)))
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundColor(.red)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground)))
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if pairing.isRunning {
            Button {
                pairing.cancel()
            } label: {
                Text("Stop")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color(.systemGray5)))
            }
            .buttonStyle(.plain)
        } else if pairing.phase != .paired {
            Button {
                pairing.start()
            } label: {
                Text(pairing.phase == .idle ? "Start Pairing" : "Try Again")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.accentColor))
            }
            .buttonStyle(.plain)
        }
    }
}
