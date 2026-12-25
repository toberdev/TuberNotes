import SwiftUI
import TNCore
import TNEditor
import TNModel
import TNRender

/// Cropping a photo: it is lifted off its page and laid level, with a box over
/// it to drag, and goes back where it was, cropped or as it was
/// (`Docs/Contract.md`, *A crop keeps the whole photo*).
struct PhotoCropView: View {
    let editor: EditorViewModel
    let request: ImageCropRequest

    @Environment(\.macaron) private var theme
    @Environment(\.windowSafeTop) private var windowSafeTop
    @Environment(\.editorSafeArea) private var safeArea
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var photo: CGImage?
    /// Where what is seen lies on the page, in the window.
    @State private var rest: Rest
    /// How the photo already lay turned, to the nearest quarter: it is shown
    /// the way up it is on the page.
    private let turned: Int
    private let first: CropBox
    @State private var box: CropBox
    /// The point of the photo that is in the middle of the view, and how large
    /// one of its pixels is there. A drag leaves both, so the box follows the
    /// hand; when it lets go the box comes to the middle, as large as it fits.
    @State private var pivot: CGPoint
    @State private var scale: CGFloat = 1
    @State private var isLifted = false
    @State private var isLeaving = false
    @State private var isApplying = false
    @State private var pull: (grip: CropBox.Grip, start: CropBox)?
    /// How much room there is for the photo, from the last layout.
    @State private var room = CGSize.zero
    /// The window is another size than the photo was lifted in, so where it
    /// lies on the page isn't known.
    @State private var isResized = false

    init(editor: EditorViewModel, request: ImageCropRequest) {
        self.editor = editor
        self.request = request
        let rest = Rest(request.placement, image: request.image)
        let turned = Int((rest.angle / 90).rounded())
        self.turned = turned
        let box = CropBox(request.image, stretch: rest.stretch, page: request.pageShape, turned: turned)
        first = box
        _rest = State(initialValue: rest)
        _box = State(initialValue: box)
        _pivot = State(initialValue: CGPoint(x: box.uprightBox.midX, y: box.uprightBox.midY))
    }

    /// Where a photo lies: the middle of what is seen of it, how large one of
    /// its pixels is, and how far round it is.
    private struct Rest {
        var middle: CGPoint
        var scale: CGFloat
        var stretch: CGFloat
        /// Degrees, past what the crop itself turns it.
        var angle: CGFloat

        init(_ placement: CGAffineTransform, image: ImageLayer) {
            let size = image.shown.shownSize
            let across = hypot(placement.a, placement.b) / CGFloat(size.width), down = hypot(placement.c, placement.d) / CGFloat(size.height)
            let isTurned = !image.shown.turns.isMultiple(of: 2)
            middle = CGPoint(x: 0.5, y: 0.5).applying(placement)
            scale = isTurned ? down : across
            stretch = isTurned ? across / down : down / across
            angle = atan2(placement.b, placement.a) * 180 / .pi
        }
    }

    var body: some View {
        GeometryReader { window in
            let area = area(in: window)
            ZStack {
                dark.ground.color
                    .ignoresSafeArea()
                    .opacity(isLifted ? 1 : 0)
                if let photo {
                    picture(photo, in: area, of: window.frame(in: .global).origin)
                        .opacity(flies || isLifted ? 1 : 0)
                }
                Color.clear
                    .contentShape(.rect)
                    .gesture(drag(in: area))
                    .accessibilityLabel("Photo being cropped")
                    .accessibilityChildren { HStack { sides } }
                controls(isWide: isWide(window.size))
                    .padding(.bottom, max(safeArea.bottom, Spacing.l))
                    .padding(.horizontal, Spacing.l)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .opacity(isLifted ? 1 : 0)
                    .allowsHitTesting(isLifted && !isApplying)
                    .macaronDenseText()
            }
            .onChange(of: area.size, initial: true) { was, size in
                room = size
                scale = fit
                if was != size { isResized = true }
            }
        }
        .environment(\.macaron, dark)
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
        .task {
            guard let photo = await editor.photo(for: request) else {
                editor.dismissCrop()
                return
            }
            self.photo = photo
            // The photo is laid where it is on the page first, and moves from
            // there.
            await Task.yield()
            withAnimation(motion) { isLifted = true }
        }
    }

    /// A photo is judged on a dark ground and the box is white, so it is dark
    /// here in every theme.
    private var dark: Theme { theme.invertsMix ? theme : .slateDark }

    // MARK: Layout

    private func isWide(_ window: CGSize) -> Bool { window.width >= Macaron.cropBarWidth + 2 * Spacing.l }

    /// The room between the window's top and the controls, the grips' own reach
    /// inside it.
    private func area(in window: GeometryProxy) -> CGRect {
        let top = MacaronGlass.top(belowSafeArea: windowSafeTop) + Spacing.xl
        let controls = (isWide(window.size) ? Macaron.cropBarHeight : Macaron.cropColumnHeight) + max(safeArea.bottom, Spacing.l)
        let side = max(safeArea.leading, safeArea.trailing) + Spacing.xl
        return CGRect(
            x: side, y: top, width: max(1, window.size.width - 2 * side), height: max(1, window.size.height - top - controls - Spacing.xl)
        )
    }

    /// The scale the box is as large at as the room lets it be. A photo of a
    /// few pixels is not blown up past telling what it is.
    private var fit: CGFloat {
        min(room.width / box.box.width, room.height / box.box.height, Macaron.cropLargestPixel)
    }

    private var motion: Animation { MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion) }
    /// What moves only to be followed doesn't, under Reduce Motion.
    private var settling: Animation? { reduceMotion ? nil : motion }
    /// Whether the photo goes to and from its page, and doesn't fade.
    private var flies: Bool { !reduceMotion && !isResized }

    /// Back in the middle, as large as it fits.
    private func settle() {
        pivot = CGPoint(x: box.uprightBox.midX, y: box.uprightBox.midY)
        scale = fit
    }

    // MARK: The photo

    /// The photo, the shade over what is cut away and the box, all drawn before
    /// any turn and turned together.
    private func picture(_ photo: CGImage, in area: CGRect, of window: CGPoint) -> some View {
        let atRest = !isLifted && flies
        let scale = atRest ? rest.scale : scale
        let size = CGSize(width: CGFloat(box.photo.width) * scale, height: CGFloat(box.photo.height) * box.stretch * scale)
        let seen = box.uprightBox.applying(CGAffineTransform(translationX: -pivot.x, y: -pivot.y)).applying(CGAffineTransform(scaleX: scale, y: scale))
        let middle = CGSize(width: size.width / 2 - pivot.x * scale, height: size.height / 2 - pivot.y * scale)
        return ZStack {
            Image(decorative: photo, scale: 1)
                .resizable()
                .frame(width: size.width, height: size.height)
                .overlay(Macaron.cropShade)
                .offset(middle)
                .opacity(isLifted ? 1 : 0)
            Image(decorative: photo, scale: 1)
                .resizable()
                .frame(width: size.width, height: size.height)
                .offset(middle)
                .mask {
                    Rectangle()
                        .frame(width: seen.width, height: seen.height)
                        .offset(x: seen.midX, y: seen.midY)
                }
            CropFrame()
                .frame(width: seen.width, height: seen.height)
                .offset(x: seen.midX, y: seen.midY)
                .opacity(isLifted ? 1 : 0)
        }
        .rotationEffect(.degrees(Double(box.turns - turned) * 90 + (atRest ? rest.angle : CGFloat(turned) * 90)))
        .position(atRest ? CGPoint(x: rest.middle.x - window.x, y: rest.middle.y - window.y) : CGPoint(x: area.midX, y: area.midY))
        .allowsHitTesting(false)
    }

    // MARK: Dragging

    /// Where the box is in the window, turned.
    private func shown(in area: CGRect) -> CGRect {
        let middle = CGPoint(x: box.uprightBox.midX - pivot.x, y: box.uprightBox.midY - pivot.y)
            .applying(CGAffineTransform(rotationAngle: CGFloat(box.turns) * .pi / 2))
        let size = CGSize(width: box.box.width * scale, height: box.box.height * scale)
        return CGRect(
            x: area.midX + middle.x * scale - size.width / 2, y: area.midY + middle.y * scale - size.height / 2, width: size.width, height: size.height
        )
    }

    private func drag(in area: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { drag in
                guard isLifted, !isApplying else { return }
                if pull == nil {
                    guard let grip = Self.grip(at: drag.startLocation, of: shown(in: area), going: drag.translation) else { return }
                    pull = (grip, box)
                }
                guard let pull else { return }
                let by = CGSize(width: drag.translation.width / scale, height: drag.translation.height / scale)
                if pull.grip.isMiddle {
                    // The box stays and the photo goes under it, as if held.
                    box.pull(.middle, from: pull.start, by: CGSize(width: -by.width, height: -by.height), least: 1)
                    pivot = CGPoint(x: box.uprightBox.midX, y: box.uprightBox.midY)
                } else {
                    box.pull(pull.grip, from: pull.start, by: by, least: max(1, Macaron.cropLeast / scale))
                }
            }
            .onEnded { _ in
                guard pull != nil else { return }
                pull = nil
                withAnimation(settling) { settle() }
            }
    }

    /// What a touch at `point` that sets off `going` has hold of. A side is
    /// pulled straight out of the box and not along itself, so a thin box can
    /// still be moved by its middle. Nil for a touch nowhere near.
    static func grip(at point: CGPoint, of box: CGRect, going: CGSize) -> CropBox.Grip? {
        let reach = Macaron.cropReach
        guard box.insetBy(dx: -reach, dy: -reach).contains(point) else { return nil }
        /// The nearer of two sides, when it is in reach.
        func near(_ at: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Int {
            let inside = min(reach, (high - low) / 3)
            if at < low + inside { return -1 }
            return at > high - inside ? 1 : 0
        }
        var grip = CropBox.Grip(across: near(point.x, box.minX, box.maxX), down: near(point.y, box.minY, box.maxY))
        guard !grip.isCorner else { return grip }
        if grip.across != 0, abs(going.height) > 2 * abs(going.width) { grip = .middle }
        if grip.down != 0, abs(going.width) > 2 * abs(going.height) { grip = .middle }
        return grip
    }

    /// The box's four sides, for VoiceOver to move a twentieth at a time.
    private var sides: some View {
        ForEach([("Top edge", 0, -1), ("Bottom edge", 0, 1), ("Left edge", -1, 0), ("Right edge", 1, 0)], id: \.0) { name, across, down in
            Rectangle()
                .accessibilityLabel(name)
                .accessibilityValue("\(Int((box.box.width / box.whole.width * 100).rounded())) by \(Int((box.box.height / box.whole.height * 100).rounded())) percent of the photo")
                .accessibilityAdjustableAction { way in
                    let step = (way == .increment ? 1 : -1) * 0.05
                    let by = CGSize(width: CGFloat(across) * step * box.whole.width, height: CGFloat(down) * step * box.whole.height)
                    box.pull(CropBox.Grip(across: across, down: down), from: box, by: by, least: 1)
                    settle()
                }
        }
    }

    // MARK: Controls

    @ViewBuilder private func controls(isWide: Bool) -> some View {
        if isWide {
            HStack(spacing: Spacing.l) {
                cancel(fillsWidth: false)
                Spacer(minLength: 0)
                shapes.fixedSize()
                turns
                Spacer(minLength: 0)
                done(fillsWidth: false)
            }
            .frame(maxWidth: Macaron.cropBarWidth)
        } else {
            VStack(alignment: .leading, spacing: Spacing.m) {
                shapes
                turns
                HStack(spacing: Spacing.m) {
                    cancel(fillsWidth: true)
                    done(fillsWidth: true)
                }
            }
            .frame(maxWidth: Macaron.cropColumnWidth)
        }
    }

    private var shapes: some View {
        Picker("Shape", selection: Binding(get: { box.shape }, set: { shape in
            withAnimation(settling) {
                box.hold(to: shape)
                settle()
            }
        })) {
            ForEach(CropBox.Shape.allCases.filter { $0 != .page || request.pageShape != nil }, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .frame(minHeight: GlassMetrics.editor.control)
    }

    private var turns: some View {
        HStack(spacing: Spacing.s) {
            GlassButton(name: "Turn left", icon: .rotateLeft) { change { $0.turn(clockwise: false) } }
            GlassButton(name: "Turn right", icon: .rotateRight) { change { $0.turn(clockwise: true) } }
            GlassButton(name: "Start over", icon: .turnOver, isEnabled: !box.isWhole(turned: turned) || box.shape != .free) {
                change { $0.startOver(turned: turned) }
            }
        }
        .environment(\.glassMetrics, .editor)
    }

    private func change(_ edit: (inout CropBox) -> Void) {
        withAnimation(settling) {
            edit(&box)
            settle()
        }
    }

    private func cancel(fillsWidth: Bool) -> some View {
        LibraryActionButton(title: "Cancel", isPrimary: false, fillsWidth: fillsWidth) {
            box.goBack(to: first)
            leave()
        }
        .keyboardShortcut(.cancelAction)
    }

    private func done(fillsWidth: Bool) -> some View {
        LibraryActionButton(title: "Done", fillsWidth: fillsWidth) {
            guard !isApplying else { return }
            isApplying = true
            Task {
                let crop = box.crop(turned: turned)
                if let placed = await editor.crop(request, to: crop) {
                    rest = Rest(placed, image: request.image.with(crop: crop))
                } else {
                    box.goBack(to: first)
                }
                leave()
            }
        }
        .keyboardShortcut(.defaultAction)
    }

    private func leave() {
        guard !isLeaving else { return }
        isLeaving = true
        isApplying = true
        withAnimation(motion) {
            isLifted = false
            settle()
        } completion: {
            editor.dismissCrop()
        }
    }
}

/// The box: its thirds in fine lines, and a bracket round each corner. White,
/// with a dark edge that is seen on a photo as white as they are.
private struct CropFrame: View {
    var body: some View {
        ZStack {
            Thirds().stroke(Macaron.cropLine, lineWidth: Macaron.line)
            Brackets().stroke(Macaron.cropMark, style: StrokeStyle(lineWidth: Macaron.cropBracket, lineCap: .round, lineJoin: .round))
        }
        .compositingGroup()
        .shadow(color: Macaron.cropEdge, radius: 1)
    }

    private struct Thirds: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            for part in [CGFloat(1), 2] {
                path.move(to: CGPoint(x: rect.minX + rect.width * part / 3, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * part / 3, y: rect.maxY))
                path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * part / 3))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * part / 3))
            }
            return path
        }
    }

    private struct Brackets: Shape {
        func path(in rect: CGRect) -> Path {
            let out = rect.insetBy(dx: -Macaron.cropBracket / 2, dy: -Macaron.cropBracket / 2)
            let arm = min(Spacing.xl, out.width / 3, out.height / 3)
            var path = Path()
            for (x, y, across, down) in [(out.minX, out.minY, 1.0, 1.0), (out.maxX, out.minY, -1, 1), (out.maxX, out.maxY, -1, -1), (out.minX, out.maxY, 1, -1)] {
                path.move(to: CGPoint(x: x, y: y + arm * down))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + arm * across, y: y))
            }
            return path
        }
    }
}
