import SwiftUI
import UIKit

extension View {
    /// Tells `act` the value this view was last drawn with: once it is drawn,
    /// and again whenever it is drawn with another.
    ///
    /// For what is kept from what is on the screen, as the room a page leaves
    /// for a panel is. `onChange` is told of the changes, and of a value that
    /// changes more than twice while one frame is made SwiftUI tells it the
    /// first two: a panel that went, and took the toolbar's line and a card along,
    /// left the page with room for it. This has no change to miss: it says what
    /// stands.
    func onDrawn<Value: Equatable>(with value: Value, _ act: @escaping (Value) -> Void) -> some View {
        background(Drawn(value: value, isMeasured: false) { value, _ in act(value) }.allowsHitTesting(false).accessibilityHidden(true))
    }

    /// The same with how tall it is drawn.
    func onHeight(_ act: @escaping (CGFloat) -> Void) -> some View { onHeight(of: 0) { _, height in act(height) } }

    /// And how it stood when it was so tall. On the view itself, and not on what
    /// it is swapped in and out of: one on its way out is still drawn.
    func onHeight<Value: Equatable>(of value: Value, _ act: @escaping (Value, CGFloat) -> Void) -> some View {
        background(Drawn(value: value, isMeasured: true, act: act).allowsHitTesting(false).accessibilityHidden(true))
    }
}

private struct Drawn<Value: Equatable>: UIViewRepresentable {
    let value: Value
    let isMeasured: Bool
    let act: (Value, CGFloat) -> Void

    func makeUIView(context: Context) -> Teller<Value> { Teller() }

    func updateUIView(_ teller: Teller<Value>, context: Context) {
        teller.wanted = value
        teller.isMeasured = isMeasured
        teller.act = act
        teller.setNeedsLayout()
    }
}

/// Says it as it is laid out, which is after SwiftUI has finished drawing and
/// before any of it is on the glass: what `act` changes is in the same frame.
private final class Teller<Value: Equatable>: UIView {
    var wanted: Value?
    var isMeasured = false
    var act: (Value, CGFloat) -> Void = { _, _ in }
    private var told: (value: Value, height: CGFloat)?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let wanted, !isMeasured || bounds.height > 0 else { return }
        let height = isMeasured ? bounds.height : 0
        guard told?.value != wanted || told?.height != height else { return }
        told = (wanted, height)
        act(wanted, height)
    }
}
