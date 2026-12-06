import SwiftUI

struct StorageScreen: View {
    @State private var breakdown = AppCacheManager.Breakdown()
    @State private var hasLoaded = false
    @State private var isClearing = false
    @State private var resultText: String?
    @State private var pending: DeleteTarget?

    private enum DeleteTarget: Identifiable {
        case queued, artwork, kept, backups

        var id: Int { hashValue }

        var title: String {
            switch self {
            case .queued: return "Delete queued songs?"
            case .artwork: return "Delete queue artwork?"
            case .kept: return "Delete kept downloads?"
            case .backups: return "Delete backups and snapshots?"
            }
        }

        var message: String {
            switch self {
            case .queued: return "This empties your song queue and removes the files and artwork waiting to be injected."
            case .artwork: return "Queued songs stay, but they will be injected without their full-size artwork."
            case .kept: return "This permanently deletes the songs the downloader saved. Songs already on your device are not affected."
            case .backups: return "This permanently deletes your saved library backups and snapshots, so you can no longer restore from them. Your music on the device is not affected."
            }
        }
    }

    private struct Category: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let color: Color
        let bytes: Int64
        var target: DeleteTarget? = nil
    }

    private var categories: [Category] {
        [
            Category(id: "cache", title: "Cache", subtitle: "Temporary files, safe to delete", icon: "trash", color: .red, bytes: breakdown.cache),
            Category(id: "queued", title: "Queued Songs", subtitle: "Files waiting to be injected", icon: "music.note.list", color: .orange, bytes: breakdown.queued, target: .queued),
            Category(id: "artwork", title: "Queue Artwork", subtitle: "Full-size artwork for queued songs", icon: "photo", color: .yellow, bytes: breakdown.artwork, target: .artwork),
            Category(id: "kept", title: "Kept Downloads", subtitle: "Songs saved by the downloader", icon: "arrow.down.circle", color: .green, bytes: breakdown.kept, target: .kept),
            Category(id: "backups", title: "Backups & Snapshots", subtitle: "Saved library backups and restore points", icon: "clock.arrow.circlepath", color: .blue, bytes: breakdown.backups, target: .backups),
            Category(id: "other", title: "Other", subtitle: "Pairing file, logs and settings", icon: "gearshape", color: Color(.systemGray2), bytes: breakdown.other)
        ]
    }

    private var canDelete: Bool {
        breakdown.cache > 0 && !isClearing
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    summaryCard
                    deleteButton
                    listCard
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .navigationTitle("ByeTunes Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await refresh()
        }
        .alert(pending?.title ?? "", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Delete", role: .destructive) {
                if let target = pending { performDelete(target) }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text(pending?.message ?? "")
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("ByeTunes")
                    .font(.title3)
                Spacer()
                Text("\(AppCacheManager.formatted(breakdown.total)) used")
                    .font(.body)
                    .foregroundColor(.secondary)
            }

            usageBar

            FlowLayout(spacing: 14) {
                ForEach(categories) { category in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(category.color)
                            .frame(width: 10, height: 10)
                        Text(category.title)
                            .font(.subheadline)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var usageBar: some View {
        GeometryReader { proxy in
            let total = max(Double(breakdown.total), 1)
            HStack(spacing: 1) {
                ForEach(categories) { category in
                    if category.bytes > 0 {
                        Rectangle()
                            .fill(category.color)
                            .frame(width: max(proxy.size.width * Double(category.bytes) / total, 3))
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: proxy.size.width, alignment: .leading)
            .background(Color(.systemGray5))
            .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .frame(height: 30)
    }

    private var deleteButton: some View {
        VStack(spacing: 8) {
            Button {
                clearCache()
            } label: {
                HStack(spacing: 10) {
                    if isClearing {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "trash.fill")
                    }
                    Text(isClearing ? "Deleting..." : "Delete Cache")
                    if !isClearing && hasLoaded {
                        Text(AppCacheManager.formatted(breakdown.cache))
                            .opacity(0.85)
                    }
                }
                .font(.title3.weight(.semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .background(canDelete ? Color.red : Color(.systemGray3))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .disabled(!canDelete)

            if let resultText {
                Text(resultText)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var listCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                HStack(spacing: 14) {
                    Image(systemName: category.icon)
                        .font(.body)
                        .foregroundColor(.primary)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.title)
                            .font(.body)
                            .foregroundColor(.primary)
                        Text(category.subtitle)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Text(AppCacheManager.formatted(category.bytes))
                        .font(.body)
                        .foregroundColor(.secondary)

                    if let target = category.target {
                        Button {
                            requestDelete(target)
                        } label: {
                            Text("Delete")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(category.bytes > 0 && !isClearing ? .red : Color(.systemGray3))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(.systemGray6))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(category.bytes == 0 || isClearing)
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)

                if index < categories.count - 1 {
                    Divider()
                        .padding(.leading, 58)
                }
            }
        }
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func refresh() async {
        breakdown = await AppCacheManager.breakdown()
        hasLoaded = true
    }

    private func requestDelete(_ target: DeleteTarget) {
        if AppCacheManager.isBusy {
            resultText = "Downloads are running. Try again when they finish."
        } else {
            pending = target
        }
    }

    private func performDelete(_ target: DeleteTarget) {
        isClearing = true
        resultText = nil
        Task {
            let freed: Int64
            switch target {
            case .queued: freed = await AppCacheManager.clearQueuedSongs()
            case .artwork: freed = await AppCacheManager.clearQueueArtwork()
            case .kept: freed = await AppCacheManager.clearKeptDownloads()
            case .backups: freed = await AppCacheManager.clearBackups()
            }
            await refresh()
            isClearing = false
            resultText = "Freed \(AppCacheManager.formatted(freed))."
        }
    }

    private func clearCache() {
        if AppCacheManager.isBusy {
            resultText = "Downloads are running. Try again when they finish."
            return
        }
        isClearing = true
        resultText = nil
        Task {
            let freed = await AppCacheManager.clear()
            await refresh()
            isClearing = false
            resultText = "Freed \(AppCacheManager.formatted(freed))."
        }
    }
}
