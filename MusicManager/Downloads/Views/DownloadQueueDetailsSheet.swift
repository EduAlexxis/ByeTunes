import SwiftUI
import Combine
import UIKit
import CryptoKit
import AVFoundation
import CommonCrypto
import SafariServices

struct DownloadQueueDetailsSheet: View {
    @ObservedObject var vm: DownloadViewModel
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)? = nil
    @State private var spotifySearchItem: DownloadQueueSnapshot.Item?
    @State private var deezerSearchItem: DownloadQueueSnapshot.Item?
    @State private var copiedItemID: String?
    @State private var copiedDeezerItemID: String?
    @State private var showCopiedBanner = false

    private func trackSearchQuery(for item: DownloadQueueSnapshot.Item) -> String {
        let strippedFeaturing = item.name.replacingOccurrences(
            of: #"\s*[\(\[](?:feat(?:\.|uring)?|ft\.?)\b[^\)\]]*[\)\]]"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        let query = strippedFeaturing
            .trimmingCharacters(in: .whitespaces)
            .folding(options: .diacriticInsensitive, locale: nil)
            .lowercased()
        return query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
    }

    private func spotifySearchURL(for item: DownloadQueueSnapshot.Item) -> URL {
        let encoded = trackSearchQuery(for: item)
        return URL(string: "https://open.spotify.com/search/\(encoded)") ?? URL(string: "https://open.spotify.com")!
    }

    private func deezerSearchURL(for item: DownloadQueueSnapshot.Item) -> URL {
        let encoded = trackSearchQuery(for: item)
        return URL(string: "https://www.deezer.com/search/\(encoded)") ?? URL(string: "https://www.deezer.com")!
    }

    private func findOnSpotify(_ item: DownloadQueueSnapshot.Item) {
        UIPasteboard.general.string = "\(item.artist) \(item.name)"
        copiedItemID = item.id
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedItemID == item.id {
                copiedItemID = nil
            }
        }
        spotifySearchItem = item
    }

    private func findOnDeezer(_ item: DownloadQueueSnapshot.Item) {
        UIPasteboard.general.string = "\(item.artist) \(item.name)"
        copiedDeezerItemID = item.id
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copiedDeezerItemID == item.id {
                copiedDeezerItemID = nil
            }
        }
        deezerSearchItem = item
    }

    var body: some View {
        let snapshot = vm.queueSnapshot()

        Group {
            if onClose == nil {
                NavigationStack { queueList(snapshot) }
            } else {
                queueList(snapshot)
            }
        }
        .sheet(item: $spotifySearchItem) { item in
            ZStack(alignment: .bottom) {
                SafariSheetView(url: spotifySearchURL(for: item))
                    .ignoresSafeArea()

                if showCopiedBanner {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text("Copied. Paste it in the search bar.")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.primary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.thinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 5)
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onAppear {
                withAnimation(.spring()) {
                    showCopiedBanner = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    withAnimation(.easeOut) {
                        showCopiedBanner = false
                    }
                }
            }
        }
        .sheet(item: $deezerSearchItem) { item in
            ZStack(alignment: .bottom) {
                SafariSheetView(url: deezerSearchURL(for: item))
                    .ignoresSafeArea()

                if showCopiedBanner {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text("Copied. Paste it in the search bar.")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.primary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.thinMaterial)
                    .clipShape(Capsule())
                    .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 5)
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onAppear {
                withAnimation(.spring()) {
                    showCopiedBanner = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    withAnimation(.easeOut) {
                        showCopiedBanner = false
                    }
                }
            }
        }
    }

    private var backgroundNote: some View {
        Text("Downloads continue in the background.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
    }

    @ViewBuilder
    private func queueList(_ snapshot: DownloadQueueSnapshot) -> some View {
        if onClose == nil {
            queueListContent(snapshot)
        } else {
            VStack(spacing: 0) {
                queueListContent(snapshot)
                if showsBackgroundNote(snapshot) {
                    backgroundNote
                }
            }
            .background(Color(.systemGroupedBackground))
        }
    }

    @ViewBuilder
    private func queueListContent(_ snapshot: DownloadQueueSnapshot) -> some View {
    List {
        Section {
            HStack(spacing: 12) {
                DownloadQueueIndicator(
                    progress: snapshot.aggregateProgress,
                    label: snapshot.queueCounterText,
                    symbol: vm.queueIndicatorSymbol
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("Download Queue")
                        .font(.headline)
                    Text(queueSummaryText(snapshot))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    
                    HStack(spacing: 8) {
                        if vm.isPaused {
                            Button {
                                vm.resumeQueue()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "play.fill")
                                        .font(.caption)
                                    Text("Resume")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundColor(.green)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .stroke(Color.green.opacity(0.4), lineWidth: 1)
                                        .background(Color.green.opacity(0.08).clipShape(Capsule()))
                                )
                            }
                            .buttonStyle(.plain)
                        } else if vm.shouldShowPauseButton {
                            Button {
                                vm.pauseQueue()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "pause.fill")
                                        .font(.caption)
                                    Text("Pause")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .stroke(Color.accentColor.opacity(0.4), lineWidth: 1)
                                        .background(Color.accentColor.opacity(0.08).clipShape(Capsule()))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        
                        if vm.shouldShowCancelButton {
                            Button {
                                vm.cancelQueue()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                    Text("Cancel All")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundColor(.red)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule()
                                        .stroke(Color.red.opacity(0.4), lineWidth: 1)
                                        .background(Color.red.opacity(0.08).clipShape(Capsule()))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.vertical, 4)

        }

        if snapshot.activeItems.isEmpty && snapshot.queuedItems.isEmpty && snapshot.doneItems.isEmpty && snapshot.failedItems.isEmpty {
            Section {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 48, weight: .light))
                        .foregroundColor(Color(.systemGray3))
                    VStack(spacing: 4) {
                        Text("Your queue is empty")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("Songs you download will show up here.")
                            .font(.subheadline)
                            .foregroundStyle(Color(.systemGray))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 56)
                .listRowBackground(Color.clear)
            }
        }

        if !snapshot.activeItems.isEmpty {
            Section {
                ForEach(snapshot.activeItems) { item in
                    queueRow(item)
                }
            } header: {
                sectionTitle("Downloading")
            }
        }

        if !snapshot.queuedItems.isEmpty {
            Section {
                ForEach(snapshot.queuedItems) { item in
                    queueRow(item)
                }
                .onDelete { offsets in
                    let ids = offsets.map { snapshot.queuedItems[$0].id }
                    DispatchQueue.main.async {
                        for id in ids {
                            vm.removeQueued(trackID: id)
                        }
                    }
                }
            } header: {
                sectionTitle("Queued", count: snapshot.queuedItems.count)
            }
        }

        if !snapshot.doneItems.isEmpty {
            Section {
                ForEach(snapshot.doneItems) { item in
                    queueRow(item)
                }
            } header: {
                HStack {
                    sectionTitle("Completed")
                    Spacer()
                    Button("Clear All") {
                        vm.clearCompleted()
                    }
                }
            }
        }

        if !snapshot.failedItems.isEmpty {
            Section {
                ForEach(snapshot.failedItems) { item in
                    queueRow(item)
                }
                .onDelete { offsets in
                    let ids = offsets.map { snapshot.failedItems[$0].id }
                    DispatchQueue.main.async {
                        for id in ids {
                            vm.removeFailed(trackID: id)
                        }
                    }
                }
            } header: {
                HStack {
                    sectionTitle("Failed")
                    Spacer()
                    Button("Clear All") {
                        vm.clearAllFailed()
                    }
                }
            }
        }
    }
    .listStyle(.insetGrouped)
    .padding(.horizontal, onClose == nil ? 0 : 16)
    .background(Color(.systemGroupedBackground))
    .safeAreaInset(edge: .bottom) {
        if onClose == nil && showsBackgroundNote(snapshot) {
            backgroundNote
        }
    }
    .safeAreaInset(edge: .top, spacing: 0) {
        if let onClose {
            HStack {
                Text("Queue Details")
                    .font(.title2.weight(.bold))
                Spacer()
                Button("Done") { onClose() }
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color(.systemBackground)))
                    .overlay(Capsule().stroke(Color(.systemGray5), lineWidth: 1))
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
            .background(Color(.systemGroupedBackground))
        }
    }
    .navigationTitle("Queue Details")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(onClose == nil ? .automatic : .hidden, for: .navigationBar)
    .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done") {
                if let onClose { onClose() } else { dismiss() }
            }
        }
    }
    }

    @ViewBuilder
    private func queueRow(_ item: DownloadQueueSnapshot.Item) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.artworkURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    ZStack {
                        Color(.tertiarySystemFill)
                        Image(systemName: "music.note")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(item.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let failureReason = item.failureReason {
                    Text(failureReason)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .padding(.top, 1)

                    if failureReason == DownloadViewModel.appleMusicUnavailableMessage {
                        HStack(spacing: 14) {
                            Button {
                                findOnSpotify(item)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: copiedItemID == item.id ? "checkmark" : "magnifyingglass")
                                        .font(.caption2)
                                    Text(copiedItemID == item.id ? "Copied, opening Spotify search…" : "Find on Spotify")
                                        .font(.caption2.weight(.semibold))
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.accentColor)

                            Button {
                                findOnDeezer(item)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: copiedDeezerItemID == item.id ? "checkmark" : "magnifyingglass")
                                        .font(.caption2)
                                    Text(copiedDeezerItemID == item.id ? "Copied, opening Deezer search…" : "Find on Deezer")
                                        .font(.caption2.weight(.semibold))
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(.accentColor)
                        }
                        .padding(.top, 2)
                    }
                }
                if item.isActive, item.state == .downloading {
                    HStack(spacing: 10) {
                        ProgressView(value: item.progress)
                            .tint(.accentColor)
                        Text("\(Int(item.progress * 100))%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.top, 3)
                }
            }

            Spacer()

            switch item.state {
            case .queued:
                Image(systemName: "clock.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.orange.opacity(0.85)))
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
            case .failed:
                Button {
                    vm.retry(trackID: item.id)
                } label: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            case .downloading, .idle:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func sectionTitle(_ title: String, count: Int? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            if let count {
                Text("\(count)")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
    }

    private func queueSummaryText(_ snapshot: DownloadQueueSnapshot) -> String {
        let downloading = snapshot.activeItems.count
        let queued = snapshot.queuedItems.count
        if vm.isPaused {
            return queued > 0 ? "Paused · \(queued) queued" : "Paused"
        }
        if downloading == 0 && queued == 0 {
            return "Nothing in the queue"
        }
        return "\(downloading) downloading · \(queued) queued"
    }

    private func showsBackgroundNote(_ snapshot: DownloadQueueSnapshot) -> Bool {
        guard !snapshot.activeItems.isEmpty || !snapshot.queuedItems.isEmpty else { return false }
        return PictureInPictureKeepAlive.shared.isEngaged && PictureInPictureKeepAlive.shared.isPictureInPictureEnabled
    }

    private func formattedSpeed(_ bps: Double) -> String {
        guard bps > 0 else { return "0 KB/s" }
        let kb = bps / 1024
        if kb < 1024 {
            return String(format: "%.0f KB/s", kb)
        }
        return String(format: "%.2f MB/s", kb / 1024)
    }
}
