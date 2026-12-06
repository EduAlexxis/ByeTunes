import SwiftUI

enum DisplayMetrics {
    static let largeDisplayMinimumSide: CGFloat = 540
    static let comfortableInsets = UIEdgeInsets(top: 28, left: 20, bottom: 20, right: 20)

    static var activeScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen }
            .first
    }

    static func isLargePhoneDisplay(_ screen: UIScreen?) -> Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone, let bounds = screen?.bounds else {
            return false
        }
        return min(bounds.width, bounds.height) >= largeDisplayMinimumSide
    }

    static func missingInsets(systemInsets: UIEdgeInsets, screen: UIScreen?) -> UIEdgeInsets {
        guard isLargePhoneDisplay(screen) else {
            return .zero
        }
        return UIEdgeInsets(
            top: max(0, comfortableInsets.top - systemInsets.top),
            left: max(0, comfortableInsets.left - systemInsets.left),
            bottom: max(0, comfortableInsets.bottom - systemInsets.bottom),
            right: max(0, comfortableInsets.right - systemInsets.right)
        )
    }
}

private final class RootInsetsApplierView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        apply()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply()
    }

    private func apply() {
        guard let window, let root = window.rootViewController else { return }
        let target = DisplayMetrics.missingInsets(
            systemInsets: window.safeAreaInsets,
            screen: window.windowScene?.screen
        )
        if root.additionalSafeAreaInsets != target {
            root.additionalSafeAreaInsets = target
        }
    }
}

private struct RootInsetsApplier: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = RootInsetsApplierView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

extension View {
    func comfortableDisplayInsets() -> some View {
        background(RootInsetsApplier())
    }
}
