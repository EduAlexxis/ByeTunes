import Combine
import Foundation

@MainActor
final class AppUpdateDownloader: ObservableObject {
    static let shared = AppUpdateDownloader()

    @Published private(set) var progress: Double?
    @Published private(set) var errorMessage: String?

    var isDownloading: Bool { progress != nil }

    func downloadAndShare(_ update: AppUpdateInfo) async {
        guard let ipaURL = update.ipaURL, progress == nil else { return }
        errorMessage = nil
        progress = 0

        do {
            let fetcher = ProgressiveDataFetcher()
            let (data, response) = try await fetcher.fetch(request: URLRequest(url: ipaURL)) { [weak self] value, _ in
                Task { @MainActor in
                    guard let self, self.progress != nil else { return }
                    self.progress = value
                }
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("app_update", isDirectory: true)
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("ByeTunes-\(update.version).ipa")
            try data.write(to: file, options: .atomic)

            progress = nil
            ShareSheetHelper.share(items: [file])
        } catch {
            progress = nil
            errorMessage = "Couldn't download the update. Try Open Releases instead."
        }
    }
}
