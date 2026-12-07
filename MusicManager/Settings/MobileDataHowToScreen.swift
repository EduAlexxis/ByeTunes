import SwiftUI

struct MobileDataHowToScreen: View {
    @AppStorage("mobileDataAcknowledged") private var acknowledged = false

    private let steps: [(String, String)] = [
        ("Connect LocalDevVPN", "Open LocalDevVPN and turn it on. Keep it on for the whole process."),
        ("Download over mobile data", "Search and download songs as usual. Downloads need the internet, so keep Airplane Mode off for now."),
        ("Tap Inject", "Tap Inject to Device or Inject as Playlist, or open On-Device Library, Library Tools or Backup & Restore. ByeTunes offers Mobile Data Mode when you are on mobile data without Wi-Fi."),
        ("Turn on Airplane Mode", "Open Control Center and tap Airplane Mode. Leave Wi-Fi off and LocalDevVPN connected, then come back to ByeTunes."),
        ("Let ByeTunes connect", "ByeTunes sees that mobile data is off and connects by itself. Keep Airplane Mode on while it works."),
        ("Turn Airplane Mode off", "When ByeTunes says it is done, turn Airplane Mode off to get the internet back, or tap Keep Airplane Mode On to do more on your phone first.")
    ]

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Using Mobile Data")
                                .font(.title2.weight(.bold))
                            Text("Beta")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Color.accentColor, lineWidth: 1))
                        }
                        Text("On mobile data without Wi-Fi, iOS refuses new connections from LocalDevVPN. Airplane Mode opens a window where the connection can be made, and the connection then keeps working until you turn Airplane Mode off.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Toggle(isOn: $acknowledged) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("I understand how this works")
                                .font(.body.weight(.semibold))
                            Text("Hides the instruction popups. ByeTunes still waits for Airplane Mode and shows a small banner at the top.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(.systemGray5), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .top, spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.footnote.weight(.bold))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(Color.accentColor))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(step.0)
                                        .font(.body.weight(.semibold))
                                    Text(step.1)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 12)
                            .padding(.horizontal, 16)
                            if index < steps.count - 1 {
                                Divider().padding(.leading, 54)
                            }
                        }
                    }
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(.systemGray5), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("GOOD TO KNOW")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(.secondary)
                            .tracking(0.5)
                        note("wifi", "Wi-Fi is the stable way. If Wi-Fi is on, none of this is needed.")
                        note("arrow.down.circle", "Downloads and Apple Music lookups need the internet. Do them before you turn Airplane Mode on.")
                        note("xmark.circle", "Turning Airplane Mode off closes the connection. The next time you inject, ByeTunes asks for Airplane Mode again.")
                        note("lock.shield", "If ByeTunes says LocalDevVPN is not connected, open it and connect it again, then come back.")
                        note("hand.raised", "Choosing Use Wi-Fi Instead hides the offer until you reopen the app.")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .navigationTitle("Using Mobile Data")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func note(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(.accentColor)
                .frame(width: 24)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
