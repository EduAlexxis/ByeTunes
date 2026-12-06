import SwiftUI

extension SettingsView {
    var storageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("STORAGE")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .tracking(0.5)

            VStack(spacing: 0) {
                NavigationLink {
                    StorageScreen()
                } label: {
                    HStack {
                        Image(systemName: "internaldrive")
                            .font(.body)
                            .foregroundColor(.primary)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("ByeTunes Storage")
                                .font(.body)
                                .foregroundColor(.primary)
                            Text("See what the app uses and delete the cache")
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
}
