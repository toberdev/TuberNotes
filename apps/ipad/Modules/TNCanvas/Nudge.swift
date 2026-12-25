import UIKit

/// A small move of what is selected, for hands that don't drag: an arrow key's,
/// ten times as far with Shift, and VoiceOver's by its actions.
enum Nudge {
    /// Both in points of the screen, so zooming in moves it by less.
    static let step: CGFloat = 1
    static let far: CGFloat = 10

    private static let ways: [(name: String, key: String, x: CGFloat, y: CGFloat)] = [
        ("Move up", UIKeyCommand.inputUpArrow, 0, -1), ("Move down", UIKeyCommand.inputDownArrow, 0, 1),
        ("Move left", UIKeyCommand.inputLeftArrow, -1, 0), ("Move right", UIKeyCommand.inputRightArrow, 1, 0),
    ]

    @MainActor static func keys(_ action: Selector) -> [UIKeyCommand] {
        ways.flatMap { way in
            [UIKeyModifierFlags(), .shift].map { flags in
                let key = UIKeyCommand(input: way.key, modifierFlags: flags, action: action)
                // The system's own use of them is moving its focus.
                key.wantsPriorityOverSystemBehavior = true
                return key
            }
        }
    }

    @MainActor static func way(of key: UIKeyCommand) -> CGVector? {
        ways.first { $0.key == key.input }.map { way in
            let length = key.modifierFlags.contains(.shift) ? far : step
            return CGVector(dx: way.x * length, dy: way.y * length)
        }
    }

    @MainActor static func actions(_ nudge: @escaping @MainActor (CGVector) -> Void) -> [UIAccessibilityCustomAction] {
        ways.map { way in
            UIAccessibilityCustomAction(name: way.name) { _ in
                nudge(CGVector(dx: way.x * far, dy: way.y * far))
                return true
            }
        }
    }
}
