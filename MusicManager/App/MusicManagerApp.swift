import SwiftUI

final class MusicManagerAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        QueuePersistenceStore.removeLegacyKeys()
        ServerStatusStore.shared.start()
        TempFileJanitor.sweepStaleFiles()
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return .all
        }
        let screen = window?.windowScene?.screen ?? DisplayMetrics.activeScreen
        return DisplayMetrics.isLargePhoneDisplay(screen) ? .allButUpsideDown : .portrait
    }
}

@main
struct MusicManagerApp: App {
    @UIApplicationDelegateAdaptor(MusicManagerAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .comfortableDisplayInsets()
        }
    }
}
