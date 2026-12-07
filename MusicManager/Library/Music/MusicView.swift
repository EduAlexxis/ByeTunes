import SwiftUI
import UniformTypeIdentifiers

struct MusicView: View {

    // MARK: - State
    @ObservedObject var manager: DeviceManager
    @Binding var songs: [SongMetadata]
    @Binding var isInjecting: Bool
    @Binding var status: String
    
    struct PlaylistModel: Identifiable, Hashable {
        let name: String
        let pid: Int64
        var id: Int64 { pid }
    }
    @State var showingMusicPicker = false
    @State var injectProgress: CGFloat = 0
    @State var showPlaylistAlert = false
    @State var playlistName = ""
    @State var showingPlaylistSheet = false
    @State var existingPlaylists: [PlaylistModel] = []
    @State var isFetchingPlaylists = false
    
    @State var isImporting = false
    @State var currentImportIndex = 0
    @State var totalImportCount = 0
    @State var importPhaseTitle = "Importing Songs"
    
    
    @State var showToast = false
    @State var toastTitle = ""
    @State var toastIcon = ""
    
    
    @State var currentInjectIndex = 0
    @State var totalInjectCount = 0
    @State var isMinimalBatchInjectionMode = false
    @State var showingBatchMetadataEditor = false
    
    
    @State var selectedSongForMatch: SongMetadata?
    @State var pendingImportedSongs: [SongMetadata] = []
    @State var pendingAlreadyImportedCount = 0
    @State var pendingImportSkippedCount = 0
    @State var detectedDuplicates: [DuplicateCandidate] = []
    @State var duplicateImportSelection: [UUID: Bool] = [:]
    @State var showingDuplicateSheet = false

    struct DuplicateCandidate: Identifiable {
        let id = UUID()
        var incoming: SongMetadata
        let matched: SongMetadata
        let reason: String
    }

    
    static var supportedAudioTypes: [UTType] {
        var types: [UTType] = [.mp3, .wav, .aiff, .mpeg4Audio, .audio, .folder]
        if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
        if let m4a = UTType(filenameExtension: "m4a") { types.append(m4a) }
        if let opus = UTType(filenameExtension: "opus") { types.append(opus) }
        return types
    }

    var importStagingDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("music_import_staging", isDirectory: true)
    }

    var shouldHideQueueDuringLargeImport: Bool {
        isImporting && totalImportCount >= Self.largeBatchThreshold
    }

    var shouldHideQueueDuringLargeInjection: Bool {
        isInjecting && isMinimalBatchInjectionMode
    }

    var shouldUseCompactQueueForLargeBatch: Bool {
        songs.count >= Self.largeBatchThreshold
    }

    var shouldUseMinimalQueueUI: Bool {
        shouldHideQueueDuringLargeImport || shouldHideQueueDuringLargeInjection || shouldUseCompactQueueForLargeBatch
    }

    var shouldShowBatchMetadataEditorTrigger: Bool {
        !songs.isEmpty && songs.count >= Self.largeBatchThreshold && !isImporting
    }

    // MARK: - Constants
    static let largeBatchThreshold = 50
    
    // MARK: - Body
    var body: some View {
        ZStack(alignment: .bottom) {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
            
            
            GeometryReader { geo in
                if geo.size.width >= Self.wideLayoutMinimumWidth {
                    wideLayout
                } else {
                    compactLayout
                        .padding(.top, max(0, 28 - geo.safeAreaInsets.top))
                }
            }
            

        
        
        if showToast {
            HStack(spacing: 12) {
                Image(systemName: toastIcon)
                    .font(.system(size: 24))
                    .foregroundColor(.secondary)
                
                Text(toastTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(.thinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(color: Color.black.opacity(0.15), radius: 10, x: 0, y: 5)
            .padding(.horizontal, 24)
            .padding(.bottom, 100) 
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(100)
        }
        }
        .sheet(isPresented: $showingMusicPicker) {
            DocumentPicker(types: Self.supportedAudioTypes + [.data, .item], allowsMultiple: true) { urls in
                handleMusicImport(urls: urls)
            }
        }
        .sheet(isPresented: $showingBatchMetadataEditor) {
            BatchMetadataEditorSheet(songs: $songs)
        }
        .sheet(item: $selectedSongForMatch) { item in
            if let index = songs.firstIndex(where: { $0.id == item.id }) {
                ManualMetadataEditor(song: $songs[index], isPresented: Binding(
                    get: { selectedSongForMatch != nil },
                    set: { if !$0 { selectedSongForMatch = nil } }
                ))
            }
        }
        .sheet(isPresented: $showingDuplicateSheet) {
            duplicateReviewSheet
        }
        .alert("Create Playlist", isPresented: $showPlaylistAlert) {
            TextField("Playlist name", text: $playlistName)
            Button("Cancel", role: .cancel) {
                playlistName = ""
            }
            Button("Create") {
                injectAsPlaylist(name: playlistName)
                playlistName = ""
            }
        } message: {
            Text("Enter a name for your new playlist")
        }
        .sheet(isPresented: $showingPlaylistSheet) {
            playlistSelectionSheet
        }
    }
    
}
