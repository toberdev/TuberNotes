import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

/// The Pencil & gestures page: which gestures it lists, what each choice
/// writes down, and that a picture always shows where the hand goes.
@Suite("The gestures page")
@MainActor
struct GestureSettingsTests {
    @Test("Only the gestures a Pencil can make are listed, and the tip and the fingers always")
    func offered() {
        let writing: [SettingsGesture] = [.scribble, .circle, .drawAndHold, .twoFingers, .threeFingers, .fingerDoubleTap]
        #expect(SettingsGesture.offered(for: PencilModel.pro.triggers) == [.squeeze, .squeezeAndWrite, .doubleTap, .holdStill] + writing)
        #expect(SettingsGesture.offered(for: PencilModel.second.triggers) == [.doubleTap, .holdStill] + writing)
        #expect(SettingsGesture.offered(for: PencilModel.usbC.triggers) == [.holdStill] + writing)
        #expect(SettingsGesture.offered(for: PencilModel.first.triggers) == [.holdStill] + writing)
    }

    @Test("Every effect a gesture can keep is a tile, or is the iPad's own setting")
    func tiles() {
        let kept: [PencilEffect] = [
            .nothing, .select(.lasso), .toggle(.ink(.ball), .bucket), .eraserAndBack, .previousTool, .undo, .redo, .nextColor, .nextWidth, .toolSettings,
            .colorPalette, .wheel,
        ]
        #expect(Set(kept.compactMap { EffectKind($0) }) == Set(EffectKind.allCases))
        #expect(EffectKind(.followSystem) == nil)
        for effect in kept { #expect(EffectKind(effect)?.effect(from: effect) == effect, "a tap on the chosen tile changes nothing") }
        #expect(EffectKind.select.effect(from: .toggle(.text, .lasso)) == .select(.text), "the first of a pair is the one tool")
        #expect(EffectKind.toggle.effect(from: .select(.erase(.standard))) == .toggle(.erase(.standard), .ink(.fountain)), "a pair is two tools")
        #expect(PencilTool.all.contains(.bucket) && WheelItem.offered.contains(.tool(.bucket)))
    }

    @Test("Each pen gesture is on or off by itself, and one turned on brings back no other")
    func penGestures() {
        // As kept with the one switch over them both turned off.
        var gestures = PenGestures(isOn: false, scribbleToErase: true, scribbleTakesShapesAndHighlights: true, circleToSelect: true, circleHold: .afterDrawing)
        #expect(!gestures.erasesByScribble && !gestures.selectsByCircle)
        gestures.selectsByCircle = true
        #expect(gestures.selectsByCircle && !gestures.erasesByScribble)
        #expect(gestures.circleHold == .afterDrawing && gestures.scribbleTakesShapesAndHighlights, "their options are as they were")
        gestures.erasesByScribble = true
        gestures.selectsByCircle = false
        #expect(gestures.erasesByScribble && !gestures.selectsByCircle)
    }

    @Test("One switch snaps lines, boxes and ovals; what three kept apart stays until it is touched")
    func snapping() {
        var shapes = ShapeFamilies(snapsAngles: false, squares: true, circles: false)
        #expect(shapes.snapsEven && !shapes.snapsAngles, "reading it changes nothing")
        shapes.snapsEven = false
        #expect(shapes == ShapeFamilies(snapsAngles: false, squares: false, circles: false))
        shapes.snapsEven = true
        #expect(shapes == .all)
    }

    @Test("Leans are said the way each hand makes them")
    func leans() {
        #expect((0..<6).map(WritingHand.right.lean) == ["Lean down", "Lean left", "Lean up and left", "Lean up", "Lean up and right", "Lean right"])
        #expect((0..<6).map(WritingHand.left.lean) == ["Lean down", "Lean right", "Lean up and right", "Lean up", "Lean up and left", "Lean left"])
        // And that is where they are.
        for hand in WritingHand.allCases {
            let ring = WheelRing(tip: .zero, hand: hand, fans: Array(repeating: .none, count: 6), held: nil, waits: false, clear: .infinite, screen: .infinite)
            for place in 0..<6 {
                let at = ring.point(of: .place(place))!, said = hand.lean(to: place)
                if said.contains("up") { #expect(at.y < -40, "\(hand) \(said)") }
                if said.contains("left") { #expect(at.x < -20, "\(hand) \(said)") }
                if said.contains("right") { #expect(at.x > 20, "\(hand) \(said)") }
            }
        }
    }

    // MARK: The pictures

    private static let word = CGSize(width: 180, height: 50)

    /// Every play a page can ask for.
    private static var plays: [GesturePlay] {
        let note = GesturePlay.Note(EffectKind.undo)
        return SettingsGesture.allCases.flatMap { gesture -> [GesturePlay] in
            switch gesture {
            case .squeeze, .doubleTap, .holdStill:
                [GesturePlay(gesture: gesture, notes: [note]), GesturePlay(gesture: gesture, opensWheel: true), GesturePlay(gesture: gesture, isOn: false)]
            case .squeezeAndWrite: SqueezeTool.allCases.map { GesturePlay(gesture: gesture, squeezed: $0) }
            case .circle: CircleHold.allCases.map { GesturePlay(gesture: gesture, circleHold: $0) } + [GesturePlay(gesture: gesture, isOn: false)]
            case .scribble, .drawAndHold: [GesturePlay(gesture: gesture), GesturePlay(gesture: gesture, isOn: false)]
            case .twoFingers, .threeFingers: [GesturePlay(gesture: gesture, notes: [note], takesBack: true), GesturePlay(gesture: gesture, opensMenu: true)]
            case .fingerDoubleTap: [GesturePlay(gesture: gesture, opensText: true)]
            }
        }
    }

    @Test("The grip and both of the hand's marks are whole in the picture, at every moment, for either hand and in a narrow page")
    func marksAreWhole() {
        for play in Self.plays {
            for hand in WritingHand.allCases {
                for width in [311.0, 406, 460, 520] {
                    let size = CGSize(width: width, height: GestureScene.size.height), picture = CGRect(origin: .zero, size: size)
                    for t in [nil] + (0...60).map({ Double($0) / 60 }) as [Double?] {
                        let moment = GestureMoment(play: play, t: t, hand: hand, size: size)
                        for mark in moment.marks(word: Self.word) {
                            #expect(picture.contains(mark), "\(play.gesture) \(hand) \(width) at \(String(describing: t)): \(mark)")
                        }
                    }
                }
            }
        }
    }

    @Test("A gesture that does nothing says nothing, and one that stands still says what it does")
    func standingStill() {
        for play in Self.plays where !play.opensWheel {
            let scene = GestureScene(play, at: nil, hand: .right, word: Self.word)
            #expect((scene.note != nil) == (!play.notes.isEmpty && play.isOn), "\(play)")
            if play.gesture == .squeeze || play.gesture == .squeezeAndWrite { #expect(scene.press == 1) }
            if play.gesture == .doubleTap { #expect(scene.tap?.near == 1 && scene.tap?.opacity == 1) }
        }
        let off = GesturePlay(gesture: .holdStill, isOn: false)
        #expect((0...60).allSatisfy { GestureScene(off, at: Double($0) / 60, hand: .right, word: Self.word).wait == nil })
    }

    @Test("The list and what is beside it share the page's room, and each has enough")
    func columns() {
        for width in stride(from: PencilSettingsPage.wide, through: 1300, by: 20) {
            let list = ListAndDetail.list(in: width)
            #expect(list >= ListAndDetail.least && list <= ListAndDetail.most)
            // Four tiles across, each wide enough for "Eraser and back".
            #expect(width - list >= 400)
        }
    }

    @Test("The wheel in the picture is whole, and each of its places is a finger across")
    func wheelIsWhole() {
        let palette = ToolPalette(store: PreferenceDefaults<ToolPaletteRecord>(key: "tn.toolPalette", UserDefaults(suiteName: "gesture-settings-\(UUID())")!))
        // As many colors as it ever has.
        let colors = ColorBook()
        for entry in ColorPalette.everyday.colors where colors.hasRoomOnToolbar { colors.putOnToolbar(entry.color) }
        #expect(colors.toolbar.count == ColorBook.mostOnToolbar)
        for hand in WritingHand.allCases {
            for width in [311.0, 406, 460, 520] {
                let size = CGSize(width: width, height: GestureScene.size.height), picture = CGRect(origin: .zero, size: size)
                let wheel = palette.wheel(.builtIn, hand: hand, round: WheelPicture.middle(in: size, hand: hand), colors: colors)
                let places = (0..<6).map { place -> CGPoint in
                    let at = wheel.ring.point(of: .place(place))!
                    return CGPoint(x: at.x * WheelPicture.scale, y: at.y * WheelPicture.scale)
                }
                for (a, b) in zip(places, places.dropFirst()) { #expect(hypot(a.x - b.x, a.y - b.y) >= 44) }
                for (place, options) in wheel.ring.options.enumerated() {
                    for option in options.indices {
                        let at = wheel.ring.point(of: .option(of: place, option))!
                        let half = WheelRing.optionSize / 2 + 2
                        let frame = CGRect(x: at.x - half, y: at.y - half, width: 2 * half, height: 2 * half)
                            .applying(CGAffineTransform(scaleX: WheelPicture.scale, y: WheelPicture.scale))
                        #expect(picture.contains(frame), "\(hand) \(width) \(place) \(option) \(frame)")
                    }
                }
            }
        }
    }

    #if DEBUG
    @Test("Each gesture can be photographed by its own name")
    func shots() {
        for gesture in SettingsGesture.allCases {
            let shot = SettingsShot(rawValue: gesture.rawValue)
            #expect(shot?.gesture == gesture && shot?.page == .pencil)
        }
    }
    #endif
}
