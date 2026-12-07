import AVKit
import AVFoundation
import UIKit
import CoreMedia

// MARK: - PairingPictureInPicture
@MainActor
final class PairingPictureInPicture: NSObject {
    static let shared = PairingPictureInPicture()

    enum Status {
        case waiting
        case paired
        case failed
    }

    var pin: String?

    private let displayLayer = AVSampleBufferDisplayLayer()
    private var hostView: UIView?
    private var controller: AVPictureInPictureController?
    private var timebase: CMTimebase?
    private var timer: Timer?
    private var resignObserver: NSObjectProtocol?
    private var status: Status = .waiting
    private var isRunning = false
    private let width = 640
    private let height = 300

    func start() {
        guard !isRunning else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            Logger.shared.log("[PairingPiP] Picture in Picture is not supported")
            return
        }
        guard !PictureInPictureKeepAlive.shared.isEngaged else {
            Logger.shared.log("[PairingPiP] Skipped, the download window is already using Picture in Picture")
            return
        }
        isRunning = true
        status = .waiting
        pin = nil
        configureLayer()
        configureController()
        renderFrame()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        resignObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.startWindow() }
        }
        Logger.shared.log("[PairingPiP] Ready | \(PictureInPictureDiagnostics.describe(host: hostView, layer: displayLayer, controller: controller))")
    }

    func finish(paired: Bool) {
        guard isRunning else { return }
        status = paired ? .paired : .failed
        renderFrame()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.stop()
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
        resignObserver = nil
        controller?.stopPictureInPicture()
        controller = nil
        displayLayer.flushAndRemoveImage()
        hostView?.removeFromSuperview()
        hostView = nil
        timebase = nil
        Logger.shared.log("[PairingPiP] Stopped")
    }

    private func startWindow() {
        guard let controller, !controller.isPictureInPictureActive else { return }
        guard controller.isPictureInPicturePossible else {
            Logger.shared.log("[PairingPiP] Cannot start yet | \(PictureInPictureDiagnostics.describe(host: hostView, layer: displayLayer, controller: controller))")
            return
        }
        controller.startPictureInPicture()
        Logger.shared.log("[PairingPiP] Start requested | \(PictureInPictureDiagnostics.describe(host: hostView, layer: displayLayer, controller: controller))")
    }

    private func configureLayer() {
        var newTimebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &newTimebase
        )
        if let newTimebase {
            CMTimebaseSetTime(newTimebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
            CMTimebaseSetRate(newTimebase, rate: 1)
            displayLayer.controlTimebase = newTimebase
            timebase = newTimebase
        }
        hostView = PictureInPictureSource.makeHost(for: displayLayer)
    }

    private func configureController() {
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: displayLayer,
            playbackDelegate: self
        )
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.requiresLinearPlayback = true
        self.controller = controller
    }

    private func renderFrame() {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { return }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        draw(in: context)
        UIGraphicsPopContext()
        guard let buffer = PictureInPictureRenderer.sampleBuffer(from: pixelBuffer, timebase: timebase) else { return }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(buffer)
    }

    private func draw(in context: CGContext) {
        let w = CGFloat(width)
        let h = CGFloat(height)
        let palette = PictureInPictureStyle.current().palette(traits: currentTraits())

        context.setFillColor(palette.background.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if let end = palette.backgroundEnd,
           let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [palette.background.cgColor, end.cgColor] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        if let icon = UIImage(named: "AppIconImage") {
            let rect = CGRect(x: 44, y: 14, width: 30, height: 30)
            context.saveGState()
            UIBezierPath(roundedRect: rect, cornerRadius: 7).addClip()
            icon.draw(in: rect)
            context.restoreGState()
        }
        text("ByeTunes", in: CGRect(x: 86, y: 15, width: 300, height: 28), font: .systemFont(ofSize: 21, weight: .bold), color: palette.label)

        let trailing: String
        switch status {
        case .paired: trailing = "Done"
        case .failed: trailing = "Stopped"
        case .waiting: trailing = pin == nil ? "Waiting" : "PIN ready"
        }
        text(trailing, in: CGRect(x: 400, y: 17, width: 196, height: 26), font: .systemFont(ofSize: 19, weight: .semibold), color: palette.secondary, alignment: .right)

        let card = CGRect(x: 24, y: 52, width: 592, height: 224)

        switch status {
        case .paired:
            symbol("checkmark.circle.fill", size: 54, color: .systemGreen, center: CGPoint(x: card.minX + 72, y: card.midY), weight: .regular)
            text("Paired", in: CGRect(x: card.minX + 132, y: card.midY - 34, width: 420, height: 30), font: .systemFont(ofSize: 26, weight: .semibold), color: palette.label)
            text("Connecting to your iPhone…", in: CGRect(x: card.minX + 132, y: card.midY + 2, width: 420, height: 24), font: .systemFont(ofSize: 18), color: palette.secondary)
        case .failed:
            symbol("exclamationmark.circle.fill", size: 54, color: .systemOrange, center: CGPoint(x: card.minX + 72, y: card.midY), weight: .regular)
            text("Pairing did not finish", in: CGRect(x: card.minX + 132, y: card.midY - 34, width: 440, height: 30), font: .systemFont(ofSize: 26, weight: .semibold), color: palette.label)
            text("Open ByeTunes to try again.", in: CGRect(x: card.minX + 132, y: card.midY + 2, width: 440, height: 24), font: .systemFont(ofSize: 18), color: palette.secondary)
        case .waiting:
            if let pin {
                drawPin(pin, in: card, palette: palette)
            } else {
                drawWaiting(in: context, card: card, palette: palette)
            }
        }
    }

    private func drawWaiting(in context: CGContext, card: CGRect, palette: PictureInPicturePalette) {
        let center = CGPoint(x: card.minX + 82, y: card.midY)
        let phase = CGFloat(CACurrentMediaTime().truncatingRemainder(dividingBy: 1.8) / 1.8)
        for offset in [0, 0.5] as [CGFloat] {
            let p = (phase + offset).truncatingRemainder(dividingBy: 1)
            let radius = 30 + 30 * p
            context.setStrokeColor(palette.accent.withAlphaComponent((1 - p) * 0.5).cgColor)
            context.setLineWidth(3)
            context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        symbol("iphone.gen3.radiowaves.left.and.right", size: 40, color: palette.accent, center: center, weight: .regular)

        let x = card.minX + 170
        text("Open Settings", in: CGRect(x: x, y: card.midY - 52, width: 400, height: 30), font: .systemFont(ofSize: 26, weight: .semibold), color: palette.label)
        text("Privacy & Security › Developer Mode", in: CGRect(x: x, y: card.midY - 16, width: 410, height: 24), font: .systemFont(ofSize: 18), color: palette.secondary)
        text("Tap “Pair with ByeTunes”", in: CGRect(x: x, y: card.midY + 12, width: 410, height: 24), font: .systemFont(ofSize: 18), color: palette.secondary)
    }

    private func drawPin(_ pin: String, in card: CGRect, palette: PictureInPicturePalette) {
        text("Type this PIN in Settings", in: CGRect(x: card.minX, y: card.minY + 26, width: card.width, height: 26), font: .systemFont(ofSize: 20, weight: .medium), color: palette.secondary, alignment: .center)
        let spaced = pin.map(String.init).joined(separator: " ")
        text(spaced, in: CGRect(x: card.minX, y: card.minY + 62, width: card.width, height: 96), font: .monospacedDigitSystemFont(ofSize: 82, weight: .bold), color: palette.label, alignment: .center)
        text("Settings › Developer Mode › Pair with ByeTunes", in: CGRect(x: card.minX, y: card.maxY - 46, width: card.width, height: 24), font: .systemFont(ofSize: 17), color: palette.secondary, alignment: .center)
    }

    private func currentTraits() -> UITraitCollection {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })
        return window?.traitCollection ?? UITraitCollection.current
    }

    private func symbol(_ name: String, size: CGFloat, color: UIColor, center: CGPoint, weight: UIImage.SymbolWeight) {
        let configuration = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        guard let image = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        image.draw(in: CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height))
    }

    private func text(_ value: String, in rect: CGRect, font: UIFont, color: UIColor, alignment: NSTextAlignment = .left) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: value, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]).draw(in: rect)
    }
}

extension PairingPictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping @Sendable () -> Void) {
        completionHandler()
    }
}

extension PairingPictureInPicture: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Logger.shared.log("[PairingPiP] Window started")
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Logger.shared.log("[PairingPiP] Window will start")
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            Logger.shared.log("[PairingPiP] Failed to start: \(PictureInPictureDiagnostics.describe(error)) | \(PictureInPictureDiagnostics.describe(host: self.hostView, layer: self.displayLayer, controller: self.controller))")
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Logger.shared.log("[PairingPiP] Window stopped")
    }
}
