import CoreGraphics
import TNModel

/// The zoom window: whether it is out, which is the tab's, and what its bar
/// asks of the app (`Docs/Contract.md`, *The zoom window shows a part of the
/// page enlarged*). What it shows and where that is on the page are the
/// runtime's.
extension EditorViewModel {
    /// The thickness of the tool in hand, asked for in the window's bar, by
    /// its button's place on the canvas.
    package struct ZoomWindowWidths: Identifiable {
        package let id: UInt64
        package let frame: CGRect
    }

    /// Out or away: the bar's button, the menu bar, its key and the window's
    /// own Close all come here. There is none in a notebook open to read only,
    /// nor in a window too small to show the page over it.
    package func setZoomWindow(out: Bool) {
        guard out != isZoomWindowOut, !out || canShowZoomWindow else { return }
        if !out { zoomWindowWidths = nil }
        isZoomWindowOut = out
    }

    package var canShowZoomWindow: Bool { !isReading && hasRoomForZoomWindow }

    /// Out, and where it can be: what the chrome makes room over.
    package var showsZoomWindow: Bool { isZoomWindowOut && canShowZoomWindow }

    /// Which way the person's lines run and which hand they write with, as
    /// the workspace last told it.
    package func apply(zoomWindow setup: ZoomWindowSetup) {
        guard setup != zoomWindowSetup else { return }
        zoomWindowSetup = setup
        applyEnvironment()
    }

    /// Where the window stands on the canvas while it is out, as the view
    /// laying the chrome out has it, and how far it lifts what else stands at
    /// the foot; nil where there is no room for it, which puts it away until
    /// there is.
    package func setZoomWindowPlace(_ place: CGRect?, lifting lift: CGFloat) {
        zoomWindowReach = lift
        binding.setZoomWindowPlace(place)
        hasRoomForZoomWindow = place != nil
    }

    /// How much higher than its own place whatever stands at the foot stands
    /// while the window is out: a toolbar parked there, the page's number, a
    /// recording's capsule, a banner.
    package var zoomWindowLift: CGFloat { showsZoomWindow ? zoomWindowReach : 0 }

    func zoomWindowWidthsRequested(at frame: CGRect) {
        guard tool.widthRun != nil else { return }
        zoomWindowWidths = ZoomWindowWidths(id: (zoomWindowWidths?.id ?? 0) + 1, frame: frame)
    }

    package func dismissZoomWindowWidths() { zoomWindowWidths = nil }
}
