import CoreGraphics
import TNModel

/// The box over a photo that is being cropped. It is kept as the photo lies on
/// the screen, turned and all, in the photo's pixels, a side of which may be
/// drawn longer than the other when the photo was stretched on its page.
struct CropBox: Equatable {
    enum Shape: CaseIterable {
        case free, square, fourByThree, page

        var title: String {
            switch self {
            case .free: "Free"
            case .square: "Square"
            case .fourByThree: "4:3"
            case .page: "Page"
            }
        }
    }

    /// What a drag has hold of: a side or a corner by which way it is from the
    /// middle, and the middle itself at none.
    struct Grip: Equatable {
        var across = 0
        var down = 0
        static let middle = Grip()
        var isCorner: Bool { across != 0 && down != 0 }
        var isMiddle: Bool { self == .middle }
    }

    let photo: PixelSize
    /// How much longer a pixel is drawn down the photo than across it.
    let stretch: CGFloat
    /// The page's width to its height, or nil where there is none.
    let page: CGFloat?
    /// Quarter turns clockwise from the way the photo came. Never brought
    /// round to 0 to 3, so that a turn is always seen going its own way.
    private(set) var turns: Int
    private(set) var shape = Shape.free
    private(set) var box: CGRect
    /// The box as it was before it was held to a shape.
    private var free: CGRect

    init(_ photo: ImageLayer, stretch: CGFloat, page: CGFloat?, turned: Int) {
        let crop = photo.shown
        self.photo = photo.naturalSize
        self.stretch = stretch
        self.page = page
        turns = crop.turns + turned
        box = .zero
        free = .zero
        box = crop.rect.applying(toTurned)
        free = box
    }

    // MARK: Where things are

    /// The photo's own size, one of its pixels across being one.
    private var upright: CGSize { CGSize(width: CGFloat(photo.width), height: CGFloat(photo.height) * stretch) }
    private var quarter: Int { ((turns % 4) + 4) % 4 }

    /// The whole photo, as it is turned.
    var whole: CGSize {
        quarter.isMultiple(of: 2) ? upright : CGSize(width: upright.height, height: upright.width)
    }

    /// From the photo's pixels to where they lie as it is turned.
    private var toTurned: CGAffineTransform {
        let size = upright
        let turn = switch quarter {
        case 1: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: size.width, ty: size.height)
        case 3: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.width)
        default: CGAffineTransform.identity
        }
        return CGAffineTransform(scaleX: 1, y: stretch).concatenating(turn)
    }

    /// The box over the photo before any turn, one of its pixels across being
    /// one.
    var uprightBox: CGRect {
        box.applying(toTurned.inverted()).applying(CGAffineTransform(scaleX: 1, y: stretch))
    }

    /// The crop it is, in whole pixels, `turned` being how the photo already
    /// lies on its page.
    func crop(turned: Int) -> ImageCrop {
        let pixels = box.applying(toTurned.inverted())
        func along(_ low: CGFloat, _ high: CGFloat, _ edge: Int) -> (Int, Int) {
            let from = min(max(Int(low.rounded()), 0), edge - 1)
            return (from, max(1, min(Int(high.rounded()), edge) - from))
        }
        let (x, width) = along(pixels.minX, pixels.maxX, photo.width), (y, height) = along(pixels.minY, pixels.maxY, photo.height)
        return ImageCrop(x: x, y: y, width: width, height: height, turns: (((turns - turned) % 4) + 4) % 4)
    }

    /// Whether it is all of the photo, the way it came.
    func isWhole(turned: Int) -> Bool { crop(turned: turned) == .whole(photo) }

    // MARK: What a person does

    /// The box pulled by `grip` from where it was when the drag began, `start`,
    /// and never smaller than `least` either way.
    mutating func pull(_ grip: Grip, from start: CropBox, by drag: CGSize, least: CGFloat) {
        let whole = whole, was = start.box
        guard !grip.isMiddle else {
            box.origin.x = min(max(was.minX + drag.width, 0), whole.width - was.width)
            box.origin.y = min(max(was.minY + drag.height, 0), whole.height - was.height)
            free = box
            return
        }
        let least = CGSize(width: min(least, was.width), height: min(least, was.height))
        /// How long the box may get along one way, held at its other side.
        func room(_ way: Int, _ low: CGFloat, _ high: CGFloat, _ edge: CGFloat) -> CGFloat {
            way > 0 ? edge - low : way < 0 ? high : 2 * min((low + high) / 2, edge - (low + high) / 2)
        }
        let most = CGSize(width: room(grip.across, was.minX, was.maxX, whole.width), height: room(grip.down, was.minY, was.maxY, whole.height))
        var width = was.width + CGFloat(grip.across) * drag.width, height = was.height + CGFloat(grip.down) * drag.height
        if let ratio {
            // The way the hand went furthest says how large, and the other
            // side follows it.
            if grip.down == 0 || (grip.isCorner && abs(width / was.width - 1) > abs(height / was.height - 1)) { height = width / ratio } else { width = height * ratio }
            let largest = min(most.width, most.height * ratio)
            width = min(max(width, least.width, least.height * ratio), largest)
            height = width / ratio
        } else {
            width = min(max(width, least.width), most.width)
            height = min(max(height, least.height), most.height)
        }
        box = CGRect(
            x: grip.across > 0 ? was.minX : grip.across < 0 ? was.maxX - width : was.midX - width / 2,
            y: grip.down > 0 ? was.minY : grip.down < 0 ? was.maxY - height : was.midY - height / 2,
            width: width, height: height
        )
        free = box
    }

    /// Held to `shape`: the largest of it in the box there was, round the same
    /// middle.
    mutating func hold(to shape: Shape) {
        self.shape = shape
        box = held
    }

    /// A quarter turn with the clock, or against it.
    mutating func turn(clockwise: Bool) {
        let size = whole
        func round(_ rect: CGRect) -> CGRect {
            clockwise
                ? CGRect(x: size.height - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
                : CGRect(x: rect.minY, y: size.width - rect.maxX, width: rect.height, height: rect.width)
        }
        free = round(free)
        box = round(box)
        turns += clockwise ? 1 : -1
        // The page doesn't turn with the photo.
        if shape == .page { box = held }
    }

    /// All of the photo, the way it came, turned back the short way.
    mutating func startOver(turned: Int) {
        let back = (((turned - turns) % 4) + 4) % 4
        turns += back == 3 ? -1 : back
        shape = .free
        box = CGRect(origin: .zero, size: whole)
        free = box
    }

    /// As it was at `first`, turned back the short way.
    mutating func goBack(to first: CropBox) {
        startOver(turned: first.quarter)
        box = first.box
        free = box
    }

    private var ratio: CGFloat? {
        switch shape {
        case .free: nil
        case .square: 1
        case .fourByThree: free.width >= free.height ? 4 / 3 : 3 / 4
        case .page: page
        }
    }

    private var held: CGRect {
        guard let ratio else { return free }
        let width = min(free.width, free.height * ratio), height = width / ratio
        return CGRect(x: free.midX - width / 2, y: free.midY - height / 2, width: width, height: height)
    }
}
