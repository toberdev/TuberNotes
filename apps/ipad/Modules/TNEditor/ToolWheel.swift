import CoreGraphics
import Foundation
import TNCore
import TNModel
import TNNotebook
import UIKit

/// What one of the wheel's places holds. The tools are `PencilTool.all`'s, so
/// a tool that joins the bindings joins the wheel.
package enum WheelItem: Hashable, Codable, Sendable {
    /// The pen last in hand, whichever kind it was. Paint bucket, which the
    /// bar's pen can hold too, has a place of its own.
    case pen
    case tool(PencilTool)
    case undo
    case redo
    case lastTool
    /// The Ask pane.
    case ask
    /// The laser, which takes a place by itself while someone presents
    /// (`WheelOptions.presenting`) and is never offered for one.
    case laser

    /// Everything a place can hold, in the bar's order.
    package static var offered: [WheelItem] {
        [.pen] + PencilTool.all.filter(\.isInstrument).map(WheelItem.tool) + [.undo, .redo, .lastTool, .ask]
    }
}

/// How the wheel is set out and shown, which is the person's.
package struct WheelOptions: Equatable, Sendable, Codable {
    /// One for each place, clockwise from the lowest for the right hand.
    package private(set) var places: [WheelItem]
    /// Seen as it opens, rather than after a pause.
    package var showsAtOnce: Bool
    /// Colors, widths and the like past the ring.
    package var showsOptions: Bool

    package init(
        places: [WheelItem] = [.tool(.text), .undo, .tool(.ink(.highlighter)), .tool(.eraser), .pen, .tool(.lasso)],
        showsAtOnce: Bool = false, showsOptions: Bool = true
    ) {
        TNPrecondition.require(Self.isWhole(places), "a wheel of \(places.count) places, or with one thing twice")
        self.places = places
        self.showsAtOnce = showsAtOnce
        self.showsOptions = showsOptions
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        places = try container.decode([WheelItem].self, forKey: .places)
        showsAtOnce = try container.decode(Bool.self, forKey: .showsAtOnce)
        showsOptions = try container.decode(Bool.self, forKey: .showsOptions)
        guard Self.isWhole(places) else {
            throw DecodingError.dataCorruptedError(forKey: .places, in: container, debugDescription: "not a wheel's places")
        }
    }

    private static func isWhole(_ places: [WheelItem]) -> Bool {
        places.count == WheelRing.placeCount && Set(places).count == places.count
    }

    package static let builtIn = WheelOptions()

    /// The places while someone presents: the laser stands where what a talk
    /// needs least stood, and every other place is as the hand knows it.
    package var presenting: [WheelItem] {
        let least: [WheelItem] = [.ask, .tool(.text), .tool(.tape), .tool(.bucket), .tool(.lasso), .lastTool, .redo]
        guard !places.contains(.laser), let place = least.lazy.compactMap({ places.firstIndex(of: $0) }).first ?? places.indices.last else { return places }
        var shown = places
        shown[place] = .laser
        return shown
    }

    /// `item` in a place. One that is already somewhere else changes places
    /// with what was here, so nothing is on the wheel twice.
    package mutating func put(_ item: WheelItem, in place: Int) {
        if let other = places.firstIndex(of: item) { places[other] = places[place] }
        places[place] = item
    }
}

/// One of the things past the ring.
package enum WheelOption: Equatable, Sendable {
    case color(ToolColor)
    case width(ToolWidth)
    case eraser(EraserMode)
    case lasso(LassoShape)
}

/// One place of a wheel that is up.
package struct WheelPlace: Equatable, Sendable {
    package let item: WheelItem
    /// The tool it puts in the hand, as it would write.
    package let tool: EditorTool?
    package let options: [WheelOption]
    /// The options the tool has now.
    package let held: Set<Int>
    /// False for what cannot be done here: typing on a whiteboard, or taking
    /// up a last tool there has not been.
    package let isOffered: Bool

    package init(item: WheelItem, tool: EditorTool?, options: [WheelOption] = [], held: Set<Int> = [], isOffered: Bool = true) {
        self.item = item
        self.tool = tool
        self.options = options
        self.held = held
        self.isOffered = isOffered
    }
}

/// The wheel that is up, for the app to draw.
package struct ToolWheel: Equatable, Sendable {
    package let ring: WheelRing
    package let places: [WheelPlace]
    package internal(set) var sight: WheelSight
    /// Which opening it is.
    package let serial: UInt64
}

/// What was picked with nothing to see, to be said beside the tip.
package struct WheelNote: Equatable, Sendable {
    package let tool: EditorTool
    /// Where the tip was, on the canvas.
    package let tip: CGPoint
    package let hand: WritingHand
    package let serial: UInt64
    /// It was the laser, over that tool.
    package let isLaser: Bool
}

/// What opening the wheel takes from the app: how the person has it, and their
/// hand.
package struct WheelSetup: Sendable {
    package let options: WheelOptions
    package let hand: WritingHand

    package init(options: WheelOptions, hand: WritingHand) {
        self.options = options
        self.hand = hand
    }
}

/// What the tip writes with when it touches during a squeeze.
package enum SqueezeTool: String, CaseIterable, Codable, Sendable {
    case lasso, boxLasso, highlighter, eraser, nothing
}

extension EditorViewModel {
    // MARK: Opening

    /// The wheel round `tip`, a point of the canvas's, held by the squeeze or
    /// the tip that asked for it. Without one, where the Pencil last was. Not
    /// under a stroke: it is the hand's that is writing.
    func openWheel(at tip: CGPoint?, _ setup: WheelSetup) {
        guard !isReading, !binding.surface.isStrokeInFlight else { return }
        let bounds = canvasHost.view.bounds
        let clear = bounds.inset(by: chromeInsets)
        let places = (isPresenting ? setup.options.presenting : setup.options.places).map { place($0, showsOptions: setup.options.showsOptions) }
        let ring = WheelRing(
            tip: tip ?? binding.surface.lastTip ?? CGPoint(x: clear.midX, y: clear.midY),
            hand: setup.hand,
            fans: places.map { $0.fan },
            held: isLaserOn ? places.firstIndex { $0.item == .laser } : places.firstIndex { place in place.tool.map { PencilTool(holding: $0).isSameInstrument(as: PencilTool(holding: tool)) } ?? false },
            waits: !setup.options.showsAtOnce,
            clear: clear,
            screen: bounds.inset(by: canvasHost.view.safeAreaInsets)
        )
        wheelsOpened += 1
        wheel = ToolWheel(ring: ring, places: places, sight: WheelSight(isShown: !ring.waits, pointed: nil, lead: ring.held), serial: wheelsOpened)
        binding.surface.openWheel(ring)
    }

    /// Puts the wheel away with nothing picked.
    package func closeWheel() {
        guard wheel != nil else { return }
        wheel = nil
        binding.surface.closeWheel()
    }

    private func place(_ item: WheelItem, showsOptions: Bool) -> WheelPlace {
        let made: EditorTool? = switch item {
        case .pen: penTool
        case .tool(let named): named.isHeld(by: tool) ? tool : palette.tool(for: named)
        case .undo, .redo, .lastTool, .ask, .laser: nil
        }
        let isOffered = switch item {
        case .tool(.text), .ask: !isWhiteboard
        case .lastTool: hasLastTool
        default: true
        }
        guard showsOptions, isOffered, let made else { return WheelPlace(item: item, tool: made, isOffered: isOffered) }
        return palette.wheelPlace(item, of: made, width: width(of: made), colors: colors)
    }

    #if DEBUG
    /// The wheel standing, for the `-TNWheel` screenshot.
    package func showWheelForScreenshot(at tip: CGPoint, pointingAt place: Int?, setup: WheelSetup) {
        openWheel(at: tip, setup)
        binding.surface.letGoOfWheel()
        if let place, let point = wheel?.ring.point(of: .place(place)) { binding.surface.leanForScreenshot(to: point) }
    }
    #endif

    // MARK: What the canvas says of it

    func wheelMoved(_ sight: WheelSight) { wheel?.sight = sight }

    func wheelClosed() { wheel = nil }

    /// A place picked without the Pencil, as VoiceOver does.
    package func pickFromWheel(_ spot: WheelSpot) {
        wheelPicked(spot, seen: true)
        binding.surface.closeWheel()
    }

    /// Everything picked goes through the call the bar's own control makes.
    func wheelPicked(_ spot: WheelSpot, seen: Bool) {
        guard let wheel else { return }
        self.wheel = nil
        let place = wheel.places[spot.place]
        guard place.isOffered else { return }
        if case .option(_, let index) = spot {
            takeUp(place.item)
            pick(place.options[index])
            return
        }
        switch place.item {
        case .pen, .tool: takeUp(place.item)
        case .lastTool: takeLastTool()
        case .undo:
            // What it took back is said, as it is for a tap of two fingers.
            if notebook.hasTextSession { undo() } else { binding.undoTapped(by: CGRect(origin: wheel.ring.tip, size: .zero)) }
            return
        case .redo:
            redo()
            return
        case .ask:
            onAskPicked?()
            return
        case .laser: setLaser(on: true)
        }
        if !seen { wheelNote = WheelNote(tool: tool, tip: wheel.ring.tip, hand: wheel.ring.hand, serial: wheel.serial, isLaser: isLaserOn) }
    }

    private func takeUp(_ item: WheelItem) {
        switch item {
        case .pen: select(.ink(lastPen))
        case .tool(.text): selectText()
        case .tool(let tool): take(tool)
        case .undo, .redo, .lastTool, .ask, .laser: TNPrecondition.fail("\(item) is no tool")
        }
    }

    private func pick(_ option: WheelOption) {
        switch option {
        case .color(let color):
            hold(color)
        case .width(let width): setWidth(width)
        case .eraser(let mode): selectEraser(mode)
        case .lasso(let shape): setLassoShape(shape)
        }
    }

    // MARK: The gestures that open it

    /// The Pencil held still where it landed, bound to `effect`.
    package func pencilHeldStill(at tip: CGPoint, effect: PencilEffect, setup: WheelSetup) {
        if effect == .wheel { openWheel(at: tip, setup) } else { perform(effect, system: .ignore, at: tip, setup: setup) }
    }

    /// What the runtime is armed with for a tip that touches during a
    /// squeeze, or nil for nothing.
    func canvasTool(of squeezed: SqueezeTool) -> CanvasTool? {
        let tool: EditorTool? = switch squeezed {
        case .lasso: .lasso(.freehand)
        case .boxLasso: .lasso(.rectangle)
        case .highlighter: palette.tool(for: InkKind.highlighter)
        case .eraser: palette.eraserTool
        case .nothing: nil
        }
        return tool.map(canvasTool(of:))
    }
}

extension ToolPalette {
    /// More colors than this would have the runs past the ring meet under the
    /// hand.
    private static let mostColors = 6

    /// A place with a tool, what stands past the ring for it, and which of
    /// that the tool has.
    fileprivate func wheelPlace(_ item: WheelItem, of tool: EditorTool, width: ToolWidth?, colors: ColorBook) -> WheelPlace {
        let colors = colors.toolbar.prefix(Self.mostColors).map { WheelOption.color($0.color) }
        let options: [WheelOption]
        let held: [WheelOption]
        switch tool {
        case .ink(_, let preset):
            options = colors + ToolWidth.allCases.map(WheelOption.width)
            held = [.color(preset.color)] + (width.map { [.width($0)] } ?? [])
        case .bucket(let color):
            options = colors
            held = [.color(color)]
        case .tape(let color):
            options = TapeLayer.colors.map { .color(ToolColor(rgba: $0)) }
            held = [.color(color)]
        case .text(let style, _):
            options = colors
            held = [.color(ToolColor(rgba: style.color))]
        case .erase(let eraser):
            options = [.eraser(.precision), .eraser(.standard), .eraser(.stroke)]
            held = [.eraser(eraser.mode)]
        case .lasso(let shape):
            options = LassoShape.allCases.map(WheelOption.lasso)
            held = [.lasso(shape)]
        }
        return WheelPlace(item: item, tool: tool, options: options, held: Set(options.indices.filter { held.contains(options[$0]) }))
    }

    /// The wheel as it would be round `tip` with nothing near it, for
    /// Settings to set out: the tools as the bar last had them.
    package func wheel(
        _ options: WheelOptions, hand: WritingHand, round tip: CGPoint, colors: ColorBook
    ) -> (ring: WheelRing, places: [WheelPlace]) {
        let places = options.places.map { item -> WheelPlace in
            let tool: EditorTool? = switch item {
            case .pen: self.tool(for: InkKind.fountain)
            case .tool(let named): self.tool(for: named)
            case .undo, .redo, .lastTool, .ask, .laser: nil
            }
            guard let tool, options.showsOptions else { return WheelPlace(item: item, tool: tool) }
            return wheelPlace(item, of: tool, width: widths.width(of: tool), colors: colors)
        }
        let anywhere = CGRect(origin: tip, size: .zero).insetBy(dx: -WheelRing.fanEnd * 2, dy: -WheelRing.fanEnd * 2)
        return (
            WheelRing(tip: tip, hand: hand, fans: places.map(\.fan), held: nil, waits: false, clear: anywhere, screen: anywhere),
            places
        )
    }
}

private extension WheelPlace {
    /// How many stand past the ring and where: colors and then widths round
    /// the wheel, and the choices of one tool past that tool.
    var fan: WheelFan {
        guard let tool else { return .none }
        let colors = options.count { if case .color = $0 { true } else { false } }
        return switch tool {
        case .ink, .bucket, .text: WheelFan([colors, options.count - colors])
        case .erase, .lasso, .tape: WheelFan([options.count], isPastItsPlace: true)
        }
    }
}
