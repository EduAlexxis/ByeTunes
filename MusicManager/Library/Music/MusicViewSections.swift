import SwiftUI

extension MusicView {
    static let wideLayoutMinimumWidth: CGFloat = 700

    var connectionBadge: some View {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(manager.heartbeatReady ? Color.green : Color.red)
                                .frame(width: 8, height: 8)
                            Text(manager.connectionStatus)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(.systemGray6))
                        .clipShape(Capsule())
    }

    var addSongsButton: some View {
                    Button {
                        showingMusicPicker = true
                    } label: {
                        HStack {
                            if isImporting {
                                ProgressView()
                                    .scaleEffect(0.8)
                                    .tint(.white)
                                    .padding(.trailing, 4)
                                Text("\(importPhaseTitle) \(currentImportIndex)/\(totalImportCount)...")
                                    .font(.body.weight(.medium))
                            } else {
                                Image(systemName: "plus")
                                    .font(.body.weight(.medium))
                                Text("Add Songs")
                                    .font(.body.weight(.medium))
                            }
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isImporting)
    }

    var injectButton: some View {
                    Button {
                        injectSongs()
                    } label: {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color(.systemBackground))
                                
                                
                                if isInjecting {
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(Color.accentColor.opacity(0.25))
                                        .frame(width: geo.size.width * injectProgress)
                                        .animation(.easeInOut(duration: 0.3), value: injectProgress)
                                }
                                
                                
                                HStack {
                                    Spacer()
                                    if isInjecting {
                                        Text("Injecting \(currentInjectIndex)/\(totalInjectCount)")
                                            .font(.body.weight(.medium))
                                    } else {
                                        Image(systemName: "arrow.down.to.line")
                                            .font(.body.weight(.medium))
                                        Text("Inject to Device")
                                            .font(.body.weight(.medium))
                                    }
                                    Spacer()
                                }
                                .foregroundColor(.primary)
                            }
                        }
                        .frame(height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color(.systemGray4), lineWidth: 1)
                    )
                    }
                    .disabled(!canStartInjection || songs.isEmpty || isInjecting)
                    .opacity(songs.isEmpty ? 0.6 : 1)
    }

    var canStartInjection: Bool {
        manager.heartbeatReady || NetworkLinks.current().mobileDataOnly
    }

    var playlistButton: some View {
                    Button {
                        isFetchingPlaylists = true

                        manager.connectForUserAction { connected in
                            DispatchQueue.main.async {
                                guard connected else {
                                    self.isFetchingPlaylists = false
                                    self.showToast(title: "Connection Failed", icon: "exclamationmark.triangle.fill")
                                    MobileDataMode.shared.actionFinished()
                                    return
                                }
                                self.manager.fetchPlaylists { playlists in
                                    self.existingPlaylists = playlists.map { PlaylistModel(name: $0.name, pid: $0.pid) }
                                    self.isFetchingPlaylists = false
                                    self.showingPlaylistSheet = true
                                }
                            }
                        }
                    } label: {
                        HStack {
                            if isFetchingPlaylists {
                                ProgressView()
                                    .padding(.trailing, 5)
                            } else {
                                Image(systemName: "text.badge.plus")
                                    .font(.body.weight(.medium))
                            }
                            Text(isFetchingPlaylists ? "Fetching..." : "Inject as Playlist")
                                .font(.body.weight(.medium))
                        }
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color(.systemGray4), lineWidth: 1)
                    )
                    }
                    .disabled(!canStartInjection || songs.isEmpty || isInjecting)
                    .opacity(songs.isEmpty ? 0.6 : 1)
    }

    func injectionWarning(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text(text)
                .fontWeight(.medium)
                .foregroundColor(.orange)
                .multilineTextAlignment(.leading)
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.2), lineWidth: 1)
        )
    }

    var shouldShowInjectionWarning: Bool {
        !songs.isEmpty && !isInjecting && !shouldUseMinimalQueueUI
    }

    var queueSection: some View {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Queue")
                            .font(.title3.weight(.semibold))
                        
                        Spacer()
                        
                        if shouldUseMinimalQueueUI {
                            Text("\(songs.count) songs")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        } else if !songs.isEmpty {
                            Text("\(songs.count) songs")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    }

                    if shouldShowBatchMetadataEditorTrigger && !shouldUseMinimalQueueUI {
                        Button {
                            showingBatchMetadataEditor = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "slider.horizontal.3")
                                Text("Review Batch Metadata")
                                    .fontWeight(.medium)
                                Spacer()
                                Text("\(songs.count)")
                                    .foregroundColor(.secondary)
                            }
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Color(.systemGray6))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    
                    if shouldUseMinimalQueueUI {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(alignment: .center, spacing: 12) {
                                ZStack {
                                    Circle()
                                        .stroke(Color(.systemGray5), lineWidth: 8)
                                        .frame(width: 48, height: 48)
                                    Circle()
                                        .trim(from: 0, to: progressRingValue)
                                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                        .frame(width: 48, height: 48)
                                        .rotationEffect(.degrees(-90))
                                    Text(progressPrimaryText)
                                        .font(.system(size: 13, weight: .semibold))
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(compactQueueTitle)
                                        .font(.headline)
                                    Text(compactQueueSubtitle)
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }

                                Spacer()
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Progress")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Text(progressCounterText)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.secondary)
                                }

                                ProgressView(value: progressValue)
                                    .tint(.accentColor)
                            }

                            if shouldShowBatchMetadataEditorTrigger {
                                Button {
                                    showingBatchMetadataEditor = true
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.subheadline.weight(.semibold))
                                        Text("Review Batch Metadata")
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text("\(songs.count)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.secondary)
                                    }
                                    .foregroundColor(.primary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .background(Color(.systemGray6))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }
                        .padding(20)
                        .background(Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color(.systemGray5), lineWidth: 1)
                        )
                    } else if songs.isEmpty {
                        
                        VStack(spacing: 16) {
                            Image(systemName: "music.note")
                                .font(.system(size: 48, weight: .light))
                                .foregroundColor(Color(.systemGray3))
                            
                            VStack(spacing: 4) {
                                Text("No songs in queue")
                                    .font(.headline)
                                    .foregroundColor(.secondary)
                                Text("Tap \"Add Songs\" to get started")
                                    .font(.subheadline)
                                    .foregroundColor(Color(.systemGray))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else {
                        
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                                    VStack(spacing: 0) {
                                        
                        let canEdit = true

                                        
                                        SongRowView(
                                            song: song,
                                            showEditButton: canEdit,
                                            onEdit: {
                                                selectedSongForMatch = song
                                            }
                                        ) {
                                            withAnimation(.easeOut(duration: 0.2)) {
                                                songs.removeAll { $0.id == song.id }
                                            }
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if canEdit {
                                                selectedSongForMatch = song
                                            }
                                        }
                                        
                                        if index < songs.count - 1 {
                                            Divider()
                                                .padding(.leading, 68)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: .infinity) 
                        .background(Color(.systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color(.systemGray5), lineWidth: 1)
                        )
                    }
                }
    }

    var compactLayout: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Music")
                        .font(.system(size: 34, weight: .bold))
                    connectionBadge
                }
            }
            .padding(.top, 0)

            VStack(spacing: 12) {
                addSongsButton
                injectButton
                playlistButton
            }

            if shouldShowInjectionWarning {
                injectionWarning("IMPORTANT: Ensure Music App is closed before injecting")
            }

            queueSection

            Spacer()
        }
        .padding(.bottom, 40)
        .padding(.horizontal, 20)
    }

    var wideLayout: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Music")
                        .font(.system(size: 34, weight: .bold))
                    HStack(spacing: 6) {
                        Circle()
                            .fill(manager.heartbeatReady ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(manager.connectionStatus)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                queueSection
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Import & Inject")
                        .font(.system(size: 34, weight: .bold))
                    Text(songs.count == 1 ? "1 song in queue" : "\(songs.count) songs in queue")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                VStack(spacing: 16) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.12))
                            .frame(width: 72, height: 72)
                        HStack(spacing: 2) {
                            Image(systemName: "music.note")
                                .font(.system(size: 26, weight: .semibold))
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .foregroundColor(.accentColor)
                    }
                    Text("Add songs to your queue")
                        .font(.title3.weight(.semibold))
                    addSongsButton
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 20))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Injection")
                        .font(.title3.weight(.semibold))
                    injectButton
                    playlistButton
                }

                if shouldShowInjectionWarning {
                    injectionWarning("IMPORTANT: Close the Music app before injecting.")
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.bottom, 20)
        .padding(.horizontal, 20)
    }
}
