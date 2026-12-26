import SwiftUI
import TNCore
import TNEditor
import TNModel
import UIKit

/// The app owns Pencil gestures. UIKit reports their phases alongside the
/// touches on the hosted page without a competing SwiftUI gesture.
final class PencilGestures: NSObject, UIPencilInteractionDelegate {
    private let editor: EditorViewModel
    private unowned let workspace: Workspace
    private weak var holder: CanvasHolder?
    /// The squeeze under way began in this window, so it ends here too, wherever
    /// the Pencil has gone meanwhile.
    private var hasSqueeze = false
    private lazy var interaction = UIPencilInteraction(delegate: self)
    var doubleTapAction: SystemPencilAction = .ignore
    var squeezeAction: SystemPencilAction = .ignore

    init(editor: EditorViewModel, workspace: Workspace) {
        self.editor = editor
        self.workspace = workspace
    }

    func attach(to holder: CanvasHolder) {
        self.holder = holder
        holder.view.addInteraction(interaction)
        editor.onTipHeld = { [weak self] tip in self?.tipHeld(at: tip) }
    }

    func detach() {
        // The tab's next host may have the canvas already, and its gestures.
        if holder?.holdsCanvas == true {
            editor.pencilSqueezeCancelled()
            editor.closeWheel()
            editor.onTipHeld = nil
        }
        holder?.view.removeInteraction(interaction)
        holder = nil
    }

    private var isActive: Bool {
        holder?.holdsCanvas == true && workspace.activeTabID == editor.notebookID && editor.colorPick == nil
    }

    /// Whether the Pencil that was tapped or squeezed, held over `spot` of this
    /// view if anywhere, is this window's. Every window on the screen may be told
    /// of it: the one the Pencil is over does it, or the one it was last on.
    private func isHere(_ spot: CGPoint?) -> Bool {
        if let spot, let view = holder?.view, view.bounds.contains(spot) { return true }
        return workspace.app.pencilsWindow === workspace
    }

    private var setup: WheelSetup {
        WheelSetup(options: workspace.pencil.wheel, hand: workspace.pencil.hand)
    }

    private func tipHeld(at tip: CGPoint) {
        guard isActive else { return }
        editor.pencilHeldStill(at: tip, effect: workspace.pencil.effect(for: .holdStill), setup: setup)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        workspace.pencil.noticed(.doubleTap)
        guard isActive, isHere(tap.hoverPose?.location) else { return }
        editor.perform(workspace.pencil.effect(for: .doubleTap), system: doubleTapAction, at: tap.hoverPose?.location, setup: setup)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        workspace.pencil.noticed(.squeeze)
        if squeeze.phase == .began { hasSqueeze = isActive && isHere(squeeze.hoverPose?.location) }
        guard hasSqueeze else { return }
        guard isActive else {
            // Something came up while it was held, and it still ends.
            if squeeze.phase != .changed {
                hasSqueeze = false
                editor.pencilSqueezeCancelled()
            }
            return
        }
        let writing = workspace.lassoOptions.squeezed, effect = workspace.pencil.effect(for: .squeeze)
        switch squeeze.phase {
        case .began:
            editor.pencilSqueezeBegan(writing: writing, effect: effect, system: squeezeAction, at: squeeze.hoverPose?.location, setup: setup)
        case .changed:
            break
        case .ended:
            editor.pencilSqueezeEnded(writing: writing, effect: effect, system: squeezeAction, at: squeeze.hoverPose?.location, setup: setup)
        case .cancelled:
            editor.pencilSqueezeCancelled()
        @unknown default:
            editor.pencilSqueezeCancelled()
        }
    }
}

extension SystemPencilAction {
    /// The system's value, which is a struct of constants rather than an
    /// enum, so a value a later iPadOS adds has no case here. That is an OS
    /// newer than this build, not a state this build made, so it is logged
    /// and the gesture does nothing, as the system's own "ignore" would.
    init(_ action: PencilPreferredAction, for trigger: PencilTrigger) {
        switch action {
        case .ignore: self = .ignore
        case .switchEraser: self = .switchEraser
        case .switchPrevious: self = .switchPrevious
        case .showColorPalette: self = .showColorPalette
        case .showInkAttributes: self = .showInkAttributes
        case .showContextualPalette: self = .showContextualPalette
        case .runSystemShortcut: self = .runSystemShortcut
        default:
            TNLog.event(.lifecycle, "the system names a Pencil action this build does not know, for \(trigger.rawValue)")
            self = .ignore
        }
    }

    /// The system's value as Settings shows it under "Follow the system":
    /// iPadOS's own words for it, in sentence case.
    var name: String {
        switch self {
        case .ignore: "Off"
        case .switchEraser: "Switch between current tool and eraser"
        case .switchPrevious: "Switch between current tool and last used"
        case .showColorPalette: "Show color palette"
        case .showInkAttributes: "Show ink attributes"
        case .showContextualPalette: "Show tool palette"
        case .runSystemShortcut: "Shortcut"
        }
    }
}
