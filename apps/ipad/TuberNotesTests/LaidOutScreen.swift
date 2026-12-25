import SwiftUI
import Testing
@testable import TNModel
@testable import TuberNotes
import UIKit

/// A screen laid out in a window of a real size, and what stands where on it,
/// told from what VoiceOver is given: every button and every word, each with
/// its frame. A picture needs a person to look at it; this says by itself what
/// is cut off, what lies over what, and what is too small to hit.
@MainActor
final class LaidOutScreen {
    struct Element: Equatable {
        let label: String
        let frame: CGRect
        let isButton: Bool
        /// Whether all of it shows, and not a part a scroll has cut.
        let isWhole: Bool
    }

    let window: UIWindow
    private let host: UIViewController

    init(_ screen: some View, in workspace: Workspace, size: CGSize, typeSize: DynamicTypeSize = .large, theme: Theme = .slate) throws {
        Self.readAloud
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        workspace.scene = scene
        host = UIHostingController(rootView: screen
            .environment(workspace)
            .environment(\.macaron, theme)
            .dynamicTypeSize(typeSize)
            .ignoresSafeArea())
        window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// SwiftUI makes the elements only for something that asks to be told of
    /// them, which a test under automation is.
    private static let readAloud: Void = {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let set = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)(1)
    }()

    /// Once they have stopped moving.
    func elements() async throws -> [Element] {
        var last: [Element] = [], same = 0
        for _ in 0..<200 where same < 3 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            let now = found()
            same = now == last && !now.isEmpty ? same + 1 : 0
            last = now
        }
        return last
    }

    private func found() -> [Element] {
        var elements: [Element] = []
        /// `shown` is what can be seen of whatever scrolls round it: a row half
        /// under the foot of a list is there as far as the foot.
        func walk(_ object: NSObject, _ depth: Int, _ shown: CGRect) {
            guard depth < 60 else { return }
            var shown = shown
            if let view = object as? UIView {
                if view.isHidden || view.alpha == 0 || view.accessibilityElementsHidden { return }
                if view is UIScrollView { shown = shown.intersection(view.convert(view.bounds, to: window)) }
            }
            if object.isAccessibilityElement {
                let whole = window.convert(object.accessibilityFrame, from: nil), part = shown.isInfinite ? whole : whole.intersection(shown)
                guard !part.isNull, part.height > 1, part.width > 1 || whole.width <= 1 else { return }
                elements.append(Element(
                    label: object.accessibilityLabel ?? object.accessibilityValue ?? "", frame: part,
                    isButton: !object.accessibilityTraits.isDisjoint(with: [.button, .toggleButton]), isWhole: part == whole
                ))
                return
            }
            let children = object.accessibilityElements?.compactMap { $0 as? NSObject } ?? []
            children.forEach { walk($0, depth + 1, shown) }
            if children.isEmpty, let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1, shown) } }
        }
        walk(host.view, 0, .infinite)
        return elements
    }

    /// What is wrong with where things stand. `small` are those whose touch is
    /// larger than what they look like. One is said only if it stays: on a busy
    /// Mac something on its way in can stand still for a few looks.
    func faults(small: (String) -> Bool = { _ in false }) async throws -> [String] {
        var last = try await faultsNow(small: small), same = 0
        for _ in 0..<20 where !last.isEmpty && same < 2 {
            try await Task.sleep(for: .milliseconds(150))
            let now = try await faultsNow(small: small)
            same = now == last ? same + 1 : 0
            last = now
        }
        return last
    }

    private func faultsNow(small: (String) -> Bool) async throws -> [String] {
        let elements = try await elements(), whole = window.bounds
        var faults = elements.isEmpty ? ["nothing is on it"] : []
        for element in elements where element.frame.width > 0 && element.frame.height > 0 {
            let frame = element.frame, name = "\(element.label.prefix(40)) at \(frame.integral)"
            if frame.minX < whole.minX - 0.5 || frame.maxX > whole.maxX + 0.5 { faults.append("cut off at the side: \(name)") }
            if frame.minY < whole.minY - 0.5 || frame.maxY > whole.maxY + 0.5 { faults.append("cut off above or below: \(name)") }
            if element.isButton, element.isWhole, !small(element.label), frame.width < 43.5 || frame.height < 43.5 { faults.append("too small: \(name)") }
        }
        let buttons = elements.filter(\.isButton)
        for (n, a) in buttons.enumerated() {
            for b in buttons.dropFirst(n + 1) {
                let shared = a.frame.intersection(b.frame)
                // One that holds another, as a row does its menu, is not over it.
                guard !shared.isNull, shared.width > 2, shared.height > 2, !a.frame.insetBy(dx: -1, dy: -1).contains(b.frame), !b.frame.insetBy(dx: -1, dy: -1).contains(a.frame) else { continue }
                faults.append("\(a.label.prefix(30)) \(a.frame.integral) lies over \(b.label.prefix(30)) \(b.frame.integral)")
            }
        }
        return faults
    }
}
