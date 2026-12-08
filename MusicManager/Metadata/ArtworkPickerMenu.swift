import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ArtworkPickerMenu: View {
    @Binding var photoItem: PhotosPickerItem?
    let onFileData: (Data) -> Void

    @State private var showingPhotos = false
    @State private var showingFiles = false

    var body: some View {
        Menu {
            Button {
                showingPhotos = true
            } label: {
                Label("Choose from Photos", systemImage: "photo.on.rectangle")
            }
            Button {
                showingFiles = true
            } label: {
                Label("Choose from Files", systemImage: "folder")
            }
        } label: {
            Label("Change Artwork", systemImage: "photo.on.rectangle")
                .font(.subheadline.weight(.medium))
        }
        .photosPicker(isPresented: $showingPhotos, selection: $photoItem, matching: .images)
        .sheet(isPresented: $showingFiles) {
            DocumentPicker(types: [.image], asCopy: true) { (url: URL?) in
                showingFiles = false
                guard let url, let data = try? Data(contentsOf: url), UIImage(data: data) != nil else { return }
                onFileData(data)
            }
        }
    }
}
