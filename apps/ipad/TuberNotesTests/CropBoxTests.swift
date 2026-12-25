import CoreGraphics
import Testing
import TNModel
@testable import TuberNotes

/// The box over a photo being cropped, and what a drag has hold of
/// (`CropBox`, `PhotoCropView`).
@Suite("Cropping a photo: the box")
@MainActor
struct CropBoxTests {
    private func photo(_ width: Int = 400, _ height: Int = 200, crop: ImageCrop? = nil) -> ImageLayer {
        ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: PixelSize(width: width, height: height), crop: crop)
    }

    private func box(_ photo: ImageLayer, stretch: CGFloat = 1, page: CGFloat? = 0.75, turned: Int = 0) -> CropBox {
        CropBox(photo, stretch: stretch, page: page, turned: turned)
    }

    @Test("It opens on the crop the photo has, however it is turned, and says that crop again")
    func opensOnTheCrop() {
        for turns in 0...3 {
            for turned in -2...2 {
                let crop = ImageCrop(x: 30, y: 20, width: 100, height: 60, turns: turns)
                #expect(box(photo(crop: crop), stretch: 1.3, turned: turned).crop(turned: turned) == crop)
            }
        }
        #expect(box(photo()).isWhole(turned: 0) && box(photo()).box == CGRect(x: 0, y: 0, width: 400, height: 200))
    }

    @Test("A side moves alone, a corner two, neither past the photo nor past the other side")
    func pulled() {
        let start = box(photo())
        var now = start
        now.pull(.init(across: 1), from: start, by: CGSize(width: -100, height: 40), least: 40)
        #expect(now.box == CGRect(x: 0, y: 0, width: 300, height: 200))
        now.pull(.init(across: -1, down: -1), from: start, by: CGSize(width: 50, height: 60), least: 40)
        #expect(now.box == CGRect(x: 50, y: 60, width: 350, height: 140))
        now.pull(.init(across: -1, down: -1), from: start, by: CGSize(width: -50, height: 900), least: 40)
        #expect(now.box == CGRect(x: 0, y: 160, width: 400, height: 40))
        // One already thinner than the least is not made larger by a touch.
        var thin = box(photo(crop: ImageCrop(x: 0, y: 0, width: 10, height: 200, turns: 0)))
        thin.pull(.init(across: 1), from: thin, by: CGSize(width: -5, height: 0), least: 40)
        #expect(thin.box.width == 10)
    }

    @Test("Moved, it stops at the photo's edges at its size")
    func moved() {
        let start = box(photo(crop: ImageCrop(x: 100, y: 50, width: 100, height: 100, turns: 0)))
        var now = start
        now.pull(.middle, from: start, by: CGSize(width: 900, height: -900), least: 1)
        #expect(now.box == CGRect(x: 300, y: 0, width: 100, height: 100))
    }

    @Test("Held to a shape it is the largest of it in the box there was, stays that shape as it is pulled, and Free gives the box back")
    func shapes() {
        for (shape, ratio) in [(CropBox.Shape.square, 1.0), (.fourByThree, 4.0 / 3), (.page, 0.75)] {
            let first = box(photo())
            var now = first
            now.hold(to: shape)
            #expect(abs(now.box.width / now.box.height - ratio) < 1e-9 && abs(now.box.height - 200) < 1e-9 && abs(now.box.midX - 200) < 1e-9)
            let held = now
            for grip in [CropBox.Grip(across: 1), .init(across: -1), .init(down: 1), .init(down: -1), .init(across: 1, down: 1), .init(across: -1, down: 1), .init(across: 1, down: -1), .init(across: -1, down: -1)] {
                for drag in [CGSize(width: 30, height: 20), CGSize(width: -70, height: -35), CGSize(width: 900, height: 900), CGSize(width: -900, height: -900)] {
                    now.pull(grip, from: held, by: drag, least: 30)
                    #expect(abs(now.box.width / now.box.height - ratio) < 1e-9, "\(shape), \(grip), \(drag)")
                    #expect(CGRect(origin: .zero, size: now.whole).insetBy(dx: -1e-6, dy: -1e-6).contains(now.box), "\(shape), \(grip), \(drag): \(now.box)")
                    #expect(min(now.box.width, now.box.height) >= 30 - 1e-6)
                    // The other side stays where it was.
                    if grip.across > 0 { #expect(abs(now.box.minX - held.box.minX) < 1e-9) }
                    if grip.down < 0 { #expect(abs(now.box.maxY - held.box.maxY) < 1e-9) }
                }
            }
            now = held
            now.hold(to: .free)
            #expect(now == first)
        }
    }

    @Test("Turned, it is the same part of the photo; the page's shape is the page's still; four turns are none; starting over is all of it, upright, the short way round")
    func turned() {
        let crop = ImageCrop(x: 30, y: 20, width: 100, height: 60, turns: 0), first = box(photo(crop: crop))
        var now = first
        now.turn(clockwise: true)
        #expect(now.crop(turned: 0) == ImageCrop(x: 30, y: 20, width: 100, height: 60, turns: 1))
        #expect(now.whole == CGSize(width: 200, height: 400) && now.box == CGRect(x: 120, y: 30, width: 60, height: 100))
        now.turn(clockwise: false)
        #expect(now == first)
        for _ in 0..<4 { now.turn(clockwise: false) }
        #expect(now.crop(turned: 0) == crop && now.turns == -4)

        var page = box(photo())
        page.hold(to: .page)
        page.turn(clockwise: true)
        #expect(abs(page.box.width / page.box.height - 0.75) < 1e-9)
        var classic = box(photo())
        classic.hold(to: .fourByThree)
        classic.turn(clockwise: true)
        #expect(abs(classic.box.width / classic.box.height - 0.75) < 1e-9, "4 by 3, on its side")

        for turns in -5...5 {
            for lies in -1...2 {
                var some = box(photo(crop: crop), turned: lies)
                for _ in 0..<abs(turns) { some.turn(clockwise: turns > 0) }
                let was = some.turns
                some.startOver(turned: lies)
                #expect(some.isWhole(turned: lies) && abs(some.turns - was) <= 2, "\(turns), \(lies)")
                some.turn(clockwise: true)
                some.goBack(to: box(photo(crop: crop), turned: lies))
                #expect(some.crop(turned: lies) == crop)
            }
        }
    }

    @Test("What a touch has hold of: a corner, a side pulled straight out, or the middle; nothing out of reach")
    func grips() {
        let box = CGRect(x: 100, y: 100, width: 300, height: 200), out = CGSize(width: 5, height: 5)
        func grip(_ x: CGFloat, _ y: CGFloat, _ going: CGSize, of box: CGRect = box) -> CropBox.Grip? { PhotoCropView.grip(at: CGPoint(x: x, y: y), of: box, going: going) }
        #expect(grip(90, 90, out) == .init(across: -1, down: -1) && grip(425, 310, out) == .init(across: 1, down: 1))
        #expect(grip(105, 200, CGSize(width: 6, height: 1)) == .init(across: -1))
        #expect(grip(105, 200, CGSize(width: 1, height: 6)) == .middle, "along a side is a move")
        #expect(grip(250, 290, CGSize(width: 0, height: 3)) == .init(down: 1))
        #expect(grip(250, 200, out) == .middle && grip(60, 200, out) == nil && grip(250, 340, out) == nil)
        // A sliver has a middle, and each of its sides.
        let sliver = CGRect(x: 100, y: 100, width: 6, height: 600)
        #expect(grip(103, 400, out, of: sliver) == .middle && grip(125, 400, CGSize(width: 9, height: 0), of: sliver) == .init(across: 1))
        #expect(grip(103, 101, CGSize(width: 0, height: 9), of: sliver) == .init(down: -1))
    }
}
