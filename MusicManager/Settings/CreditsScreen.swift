import SwiftUI

struct CreditsScreen: View {
    private struct Entry: Identifiable {
        let name: String
        let role: String?
        let icon: String
        let color: Color
        let url: URL?

        var id: String { name }
    }

    private let entries: [Entry] = [
        Entry(name: "EduAlexxis", role: nil, icon: "person.crop.circle.fill", color: .blue, url: URL(string: "https://github.com/EduAlexxis")),
        Entry(name: "stossy11", role: nil, icon: "person.crop.circle.fill", color: .indigo, url: URL(string: "https://github.com/stossy11")),
        Entry(name: "u/Zephyrax_g14", role: nil, icon: "paintbrush.fill", color: .orange, url: nil),
        Entry(name: "jkcoxson", role: "idevice", icon: "hammer.fill", color: .gray, url: URL(string: "https://github.com/jkcoxson/idevice")),
        Entry(name: "lostfnm", role: "Discovered the exploit behind hotd0g", icon: "lock.open.fill", color: .red, url: URL(string: "https://github.com/lostfnm/hotd0g")),
        Entry(name: "YangJiiii", role: "blobswap, a simpler re-implementation of hotd0g", icon: "wand.and.stars", color: .teal, url: URL(string: "https://github.com/YangJiiii/blobswap"))
    ]

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AppEdition.fullName)
                            .font(.title3.weight(.bold))
                        Text("\(AppEdition.displayVersion), based on ByeTunes \(AppEdition.baseVersion)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            row(entry)
                            if index < entries.count - 1 {
                                Divider().padding(.leading, 56)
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
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(_ entry: Entry) -> some View {
        let content = HStack(spacing: 12) {
            Image(systemName: entry.icon)
                .font(.system(size: 18))
                .foregroundColor(entry.color)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.body.weight(.medium))
                    .foregroundColor(.primary)
                if let role = entry.role {
                    Text(role)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if entry.url != nil {
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundColor(Color(.systemGray3))
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)

        if let url = entry.url {
            Link(destination: url) { content }
        } else {
            content
        }
    }
}
