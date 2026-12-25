import SwiftUI
import TNLibrary
import TNModel

/// One side of a flashcard, or part of one: as large as it fits, and no larger
/// than `most` times its size, in the middle of the room it has.
struct CardPicture: View {
    let drawing: ElementDrawing
    let notebook: NotebookID
    /// What its picture is kept by.
    let name: String
    var files: [AssetRef: Data] = [:]
    var most: CGFloat = CardPicture.most
    /// Parts of it that can be touched, by their boxes in its own points.
    var parts: [Part] = []
    var touch: (Int) -> Void = { _ in }

    struct Part: Identifiable, Equatable {
        let id: Int
        let box: CGRect
        /// What touching it does, for VoiceOver.
        let label: String
    }

    /// Handwriting is written close to the page and a card is read from
    /// farther off.
    static let most: CGFloat = 1.8
    /// A strip's edge and a shape's line are drawn past their boxes.
    private static let margin: CGFloat = 5

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var face: CardDesk.Face?

    static func box(of drawing: ElementDrawing) -> CGRect { drawing.isEmpty ? .zero : drawing.box.insetBy(dx: -margin, dy: -margin) }

    static func scale(of box: CGRect, in room: CGSize, most: CGFloat = CardPicture.most) -> CGFloat {
        max(min(most, room.width / max(box.width, 1), room.height / max(box.height, 1)), 0)
    }

    private struct Shown: Hashable {
        let name: String
        let pixels: CGFloat
        let isDark: Bool
        let strokes: Int
        let layers: [LayerID]
    }

    var body: some View {
        GeometryReader { room in
            let box = Self.box(of: drawing), scale = Self.scale(of: box, in: room.size, most: most)
            // Whole steps, so a window being resized is not drawn at each.
            let pixels = (scale * displayScale * 4).rounded(.up) / 4
            ZStack(alignment: .topLeading) {
                ForEach(parts) { part in
                    let place = part.box.insetBy(dx: -Spacing.xs / max(scale, 0.1), dy: -Spacing.xs / max(scale, 0.1))
                    RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
                        .fill(theme.hover.color)
                        .frame(width: place.width * scale, height: place.height * scale)
                        .accessibilityElement()
                        .accessibilityLabel(part.label)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { touch(part.id) }
                        .offset(x: (place.minX - box.minX) * scale, y: (place.minY - box.minY) * scale)
                        .transition(.opacity)
                }
                if let face {
                    Image(decorative: face.image, scale: 1)
                        .resizable()
                        .frame(width: face.part.width * scale, height: face.part.height * scale)
                        .offset(x: (face.part.minX - box.minX) * scale, y: (face.part.minY - box.minY) * scale)
                }
            }
            .frame(width: box.width * scale, height: box.height * scale, alignment: .topLeading)
            .contentShape(Rectangle().inset(by: -Self.reach))
            .gesture(SpatialTapGesture().onEnded { tap in
                let at = CGPoint(x: tap.location.x / max(scale, 0.01) + box.minX, y: tap.location.y / max(scale, 0.01) + box.minY)
                if let part = Self.part(at: at, among: parts, within: Self.reach / max(scale, 0.01)) { touch(part) }
            }, isEnabled: !parts.isEmpty)
            .frame(width: room.size.width, height: room.size.height)
            .task(id: Shown(name: name, pixels: pixels, isDark: theme.invertsMix, strokes: drawing.ink.strokes.count, layers: drawing.layers.map(\.id))) {
                guard scale > 0, !drawing.isEmpty else {
                    face = nil
                    return
                }
                let made = await workspace.cards.face(
                    of: drawing, in: notebook, scale: pixels, appearance: theme.invertsMix ? .dark : .light, called: name, files: files
                )
                guard !Task.isCancelled else { return }
                face = made
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityHidden(parts.isEmpty)
    }

    /// How far from a part a touch still means it.
    static let reach: CGFloat = 22

    /// The part at `point`, or the nearest within `reach` of it: lines of
    /// writing lie closer together than fingers do.
    static func part(at point: CGPoint, among parts: [Part], within reach: CGFloat) -> Int? {
        func distance(_ box: CGRect) -> CGFloat {
            hypot(max(box.minX - point.x, 0, point.x - box.maxX), max(box.minY - point.y, 0, point.y - box.maxY))
        }
        return parts.min { (distance($0.box), $0.box.width * $0.box.height) < (distance($1.box), $1.box.width * $1.box.height) }
            .flatMap { distance($0.box) <= reach ? $0.id : nil }
    }
}
