import TNCore
import TNModel
import UIKit

/// The system's color picker, for the words an open box has selected. Each
/// choice is made as it is touched.
@MainActor
final class TextPicker: NSObject, UIColorPickerViewControllerDelegate, UIPopoverPresentationControllerDelegate {
    private let style: TextStyle
    private let onAction: @MainActor (TextAction) -> Void
    private let onEnd: @MainActor () -> Void
    private var hasEnded = false

    init(style: TextStyle, onAction: @escaping @MainActor (TextAction) -> Void, onEnd: @escaping @MainActor () -> Void) {
        self.style = style
        self.onAction = onAction
        self.onEnd = onEnd
    }

    func controller(from view: UIView, at rect: CGRect) -> UIViewController {
        let controller = UIColorPickerViewController()
        controller.supportsAlpha = false
        controller.selectedColor = style.color.uiColor
        controller.delegate = self
        controller.modalPresentationStyle = .popover
        controller.popoverPresentationController?.sourceView = view
        controller.popoverPresentationController?.sourceRect = rect
        controller.popoverPresentationController?.delegate = self
        return controller
    }

    private func end() {
        guard !hasEnded else { return }
        hasEnded = true
        onEnd()
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
        guard !continuously, let picked = color.rgba8 else { return }
        onAction(.color(picked))
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) { end() }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { end() }
}

private extension UIColor {
    /// Opaque, in sRGB, as a run keeps it.
    var rgba8: RGBA8? {
        guard let color = cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let parts = color.components, parts.count >= 3 else { return nil }
        func byte(_ part: CGFloat) -> UInt8 { UInt8((min(max(part, 0), 1) * 255).rounded()) }
        return RGBA8(red: byte(parts[0]), green: byte(parts[1]), blue: byte(parts[2]), alpha: 255)
    }
}
