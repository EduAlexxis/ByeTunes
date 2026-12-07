import AVKit
import UIKit

@MainActor
enum PictureInPictureDiagnostics {
    static func describe(host: UIView?, layer: AVSampleBufferDisplayLayer, controller: AVPictureInPictureController?) -> String {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
        let idiom: String
        switch UIDevice.current.userInterfaceIdiom {
        case .phone: idiom = "phone"
        case .pad: idiom = "pad"
        default: idiom = "other"
        }
        let sizeClass: String
        switch window?.traitCollection.horizontalSizeClass {
        case .compact?: sizeClass = "compact"
        case .regular?: sizeClass = "regular"
        default: sizeClass = "unknown"
        }
        let state: String
        switch UIApplication.shared.applicationState {
        case .active: state = "active"
        case .inactive: state = "inactive"
        default: state = "background"
        }
        let layerStatus: String
        switch layer.status {
        case .unknown: layerStatus = "unknown"
        case .rendering: layerStatus = "rendering"
        case .failed: layerStatus = "failed"
        @unknown default: layerStatus = "other"
        }
        let windowSize = window.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height))" } ?? "none"
        let screenSize = window?.windowScene?.screen.bounds.size ?? UIScreen.main.bounds.size
        let hostFrame = host.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "none"
        let layerFrame = "\(Int(layer.frame.width))x\(Int(layer.frame.height))"
        let hostInWindow = host?.window != nil
        let hostHidden = host?.isHidden ?? false
        let hostAlpha = host?.alpha ?? 0
        return "idiom=\(idiom) sizeClass=\(sizeClass) app=\(state) scenes=\(scenes.count) window=\(windowSize) screen=\(Int(screenSize.width))x\(Int(screenSize.height)) host=\(hostFrame) hostInWindow=\(hostInWindow) hostHidden=\(hostHidden) hostAlpha=\(hostAlpha) layer=\(layerFrame) layerStatus=\(layerStatus) supported=\(AVPictureInPictureController.isPictureInPictureSupported()) possible=\(controller?.isPictureInPicturePossible ?? false) active=\(controller?.isPictureInPictureActive ?? false) suspended=\(controller?.isPictureInPictureSuspended ?? false)"
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) code=\(ns.code) \(ns.localizedDescription) info=\(ns.userInfo)"
    }
}

@MainActor
enum PictureInPictureSource {
    static func makeHost(for layer: AVSampleBufferDisplayLayer) -> UIView {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })
        let wide = window?.traitCollection.horizontalSizeClass == .regular
        let bounds = window?.bounds ?? CGRect(x: 0, y: 0, width: 2, height: 2)
        let size = wide ? bounds.size : CGSize(width: 2, height: 2)

        layer.videoGravity = .resizeAspect
        layer.frame = CGRect(origin: .zero, size: size)

        let host = UIView(frame: CGRect(origin: .zero, size: size))
        host.isUserInteractionEnabled = false
        host.layer.addSublayer(layer)
        if wide {
            window?.insertSubview(host, at: 0)
        } else {
            window?.addSubview(host)
        }
        Logger.shared.log("[PiP] Source view: wide=\(wide) size=\(Int(size.width))x\(Int(size.height)) alpha=\(host.alpha) behind=\(wide)")
        return host
    }
}
