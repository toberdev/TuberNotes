import CoreGraphics
import TNCore
import TNModel
import TNNotebook
import UIKit

/// Presenting, as one open notebook has it (`Docs/Contract.md`, *The other
/// screen has the page and nothing else*): what an audience is shown of it, the
/// laser, and My notes. Whether there is another screen, how long it has been
/// and when it ends are the app's.
extension EditorViewModel {
    package var isPresenting: Bool { audience != nil }

    /// What an audience is shown from now on; nil ends it, and the tool and the
    /// notebook are as they were before.
    package func present(_ setup: AudienceSetup?) {
        guard setup != audience else { return }
        if setup == nil {
            isLaserOn = false
            previousIsLaser = false
            putAsideAway()
        }
        audience = setup
        applyEnvironment()
    }

    /// The page for whoever it is presented to, in a view that follows it by
    /// itself and is drawn at most `frames` times a second.
    package func audienceView(frames: Float) -> UIView { binding.surface.audienceView(frames: frames) }

    // MARK: The laser

    /// One of the laser's colors.
    package struct LaserColor: Equatable, Sendable, Identifiable {
        package let name: String
        package let color: RGBA8
        package var id: String { name }
    }

    package static let laserColors = [
        LaserColor(name: "Red", color: RGBA8(red: 0xE6, green: 0x23, blue: 0x2E, alpha: 0xFF)),
        LaserColor(name: "Green", color: RGBA8(red: 0x16, green: 0x9B, blue: 0x62, alpha: 0xFF)),
        LaserColor(name: "Blue", color: RGBA8(red: 0x1D, green: 0x6F, blue: 0xC4, alpha: 0xFF)),
    ]

    /// The laser, in the hand or put down for the tool that was there. It lies
    /// over that tool as the ruler does, so nothing about it is remembered, and
    /// there is none but while presenting.
    package func setLaser(on isOn: Bool) {
        guard isOn != isLaserOn else { return }
        guard isOn else { return putLaserDown() }
        guard isPresenting else { return }
        closeWheel()
        finishHandwriting(keeping: true)
        isLaserOn = true
        applyEnvironment()
    }

    package func setLaserColor(_ color: LaserColor) {
        guard color != laserColor else { return }
        laserColor = color
        if isLaserOn { applyEnvironment() }
    }

    /// Back to the tool there was, and the laser is the last tool.
    func putLaserDown() {
        guard isLaserOn else { return }
        isLaserOn = false
        previousIsLaser = true
        applyEnvironment()
    }

    /// Whether the tool before this one was the laser, and can be again.
    var goesBackToLaser: Bool { previousIsLaser && isPresenting && !isLaserOn }

    /// What a Pencil's gesture does about the laser, or false where it is
    /// about the tool under it. In a notebook open to read only the laser is
    /// all there is to take up and to put down.
    func performPresenting(_ effect: PencilEffect) -> Bool {
        guard isPresenting else { return false }
        switch effect {
        case .previousTool, .eraserAndBack:
            if isReading {
                setLaser(on: !isLaserOn)
            } else if isLaserOn, effect == .eraserAndBack {
                selectEraser()
            } else if isLaserOn {
                putLaserDown()
            } else if goesBackToLaser, effect == .previousTool || PencilTool.eraser.isHeld(by: tool) {
                setLaser(on: true)
            } else {
                return false
            }
            return true
        case .nextColor:
            guard isLaserOn, let at = Self.laserColors.firstIndex(of: laserColor) else { return false }
            setLaserColor(Self.laserColors[(at + 1) % Self.laserColors.count])
            return true
        case .select(let target), .toggle(let target, _):
            guard isLaserOn, !isReading else { return isLaserOn }
            take(target)
            return true
        // The laser has no thickness and no settings.
        case .nextWidth, .toolSettings, .colorPalette: return isLaserOn
        case .followSystem, .nothing, .undo, .redo, .wheel: return false
        }
    }

    // MARK: My notes

    package enum AsideState: Equatable, Sendable {
        case loading, ready
        /// What is kept can't be read, and nothing is written over it.
        case unreadable
    }

    /// Where My notes are written. One view for as long as the notebook is
    /// open, on the page being read.
    package func asideView() -> UIView { binding.surface.asideView() }

    /// My notes come up, or fold away with what an undo knows of them kept: it
    /// brings them back up.
    package func showAside(_ isShown: Bool) {
        guard isShown != showsAside, !isShown || isPresenting else { return }
        showsAside = isShown
        applyEnvironment()
        followAside()
    }

    /// Nobody will see them for a while: an undo no longer reaches them.
    package func putAsideAway() {
        showsAside = false
        asidePage = nil
        notebook.putAsidesAway()
        canUndo = !isReading && (notebook.canUndo || notebook.hasTextSession)
        canRedo = !isReading && (notebook.canRedo || notebook.hasTextSession)
        applyEnvironment()
    }

    /// Those of the page being read, whenever that may be another.
    func followAside() {
        let page = notebook.currentPageID
        guard showsAside, asidePage != page else { return }
        asidePage = page
        if let held = notebook.aside(of: page) {
            asideState = .ready
            return binding.surface.installAside(held, beside: page)
        }
        asideState = .loading
        binding.surface.installAside(nil, beside: page)
        Task {
            let ink = await notebook.takeUpAside(of: page)
            // Also while they are folded away: they come up as they are here.
            guard asidePage == page else { return }
            asideState = ink == nil ? .unreadable : .ready
            if let ink { binding.surface.installAside(ink, beside: page) }
        }
    }

    /// An undo or a redo changed them.
    func asideRestored(_ page: PageID, _ ink: Ink) {
        if asidePage == page {
            asideState = .ready
            binding.surface.installAside(ink, beside: page)
        }
        if !showsAside { onAsideRestored?() }
    }

    /// The pen or the eraser that writes in them: the one in hand, or the pen
    /// held last while something else is.
    var asideTool: CanvasTool? {
        guard showsAside, !isReading else { return nil }
        return switch tool {
        case .ink, .erase: canvasTool(of: tool)
        case .bucket, .lasso, .text, .tape: canvasTool(of: penTool)
        }
    }

    /// Whether the page being read has some.
    package func hasAside() async -> Bool { await notebook.hasAside(notebook.currentPageID) }
    /// Whether any page has, for an export to say they stay out of it.
    package func hasAsides() async -> Bool { await notebook.hasAsides() }
}
