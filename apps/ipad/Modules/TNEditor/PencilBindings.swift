import Foundation
import Observation
import TNCore
import TNModel

// The Pencil's own gestures, in the vocabulary of the drawn ones: a trigger is something the person
// did with the Pencil, an effect is what the editor does about it, and the
// bindings join the two as a preference the person edits.
//
// These triggers are made on the Pencil's barrel, not drawn on the page, so
// they point at no strokes and their effects act on the editor: a tool, the
// history, a panel. The drawn triggers' bindings are the palette's
// (`GestureBindings`), because their effects act on the strokes a trigger
// points at, which is a different list. Both are maps from a trigger to an
// effect, so either list grows by a case and its arm: a drawn trigger
// joining this map would be a case here and an effect carrying a
// `GestureEffect`, and no other line would move.

/// A gesture on the Pencil itself. The system reports two: a double tap on
/// the flat side, on every Pencil that has one, and a squeeze, on Apple Pencil
/// Pro alone. The canvas reports the third, which every Pencil can make: the
/// tip held still where it landed (`TipHold`).
package enum PencilTrigger: String, CaseIterable, Codable, Sendable {
    case doubleTap
    case squeeze
    case holdStill
}

/// Which Pencil a person writes with, as Settings asks. UIKit names none, so
/// until they say, only what one of them could have done is known of it.
package enum PencilModel: String, CaseIterable, Codable, Sendable {
    case pro, second, usbC, first

    /// The gestures it can make. The tip works on all of them.
    package var triggers: [PencilTrigger] {
        switch self {
        case .pro: [.squeeze, .doubleTap, .holdStill]
        case .second: [.doubleTap, .holdStill]
        case .usbC, .first: [.holdStill]
        }
    }
}

/// A tool a binding names: what the bar would put in the hand, by its kind
/// and never by its preset, so a pen bound to a gesture writes in whatever
/// colour and width the palette last held for it.
package enum PencilTool: Hashable, Codable, Sendable {
    case ink(InkKind)
    case bucket
    /// The eraser in whichever mode the palette last held.
    case eraser
    /// The eraser in one mode, whichever the palette last held.
    case erase(EraserMode)
    /// The lasso, drawn the way its menu last left it.
    case lasso
    case text
    case tape

    /// Every tool a binding can name, in the bar's order.
    package static var all: [PencilTool] {
        InkKind.pens.map(PencilTool.ink) + [.bucket, .ink(.highlighter), .eraser] + EraserMode.allCases.map(PencilTool.erase) + [.lasso, .text, .tape]
    }

    /// The tool in hand, named exactly: its kind, and an eraser's mode.
    package init(holding tool: EditorTool) {
        switch tool {
        case .ink(let kind, _): self = .ink(kind)
        case .bucket: self = .bucket
        case .erase(let eraser): self = .erase(eraser.mode)
        case .lasso: self = .lasso
        case .text: self = .text
        case .tape: self = .tape
        }
    }

    /// Whether `tool` is this one. The eraser, named without a mode, is
    /// every eraser.
    package func isHeld(by tool: EditorTool) -> Bool {
        let held = PencilTool(holding: tool)
        if self == .eraser, case .erase = held { return true }
        return held == self
    }

    /// Whether the two are the same instrument on the bar: the eraser's three
    /// modes are one, because the eraser's menu changes its mode rather than
    /// the tool, and "the tool before" is never another of its modes.
    package func isSameInstrument(as other: PencilTool) -> Bool {
        switch (self, other) {
        case (.erase, .erase), (.erase, .eraser), (.eraser, .erase), (.eraser, .eraser): true
        default: self == other
        }
    }
}

extension PencilTool {
    /// Whether it is an instrument of its own on the bar, rather than one
    /// kind of the pen or one mode of the eraser.
    package var isInstrument: Bool {
        switch self {
        case .ink(let kind): !kind.isPen
        case .erase: false
        default: true
        }
    }

    /// The names the synthesized encoder writes, and `askLasso`, a second
    /// lasso the app had until 2026-12-22. A binding kept with it is the
    /// lasso, so taking it out costs nobody the rest of their record.
    private enum Saved: String, CodingKey {
        case ink, bucket, eraser, erase, lasso, askLasso, text, tape
    }

    private enum SavedValue: String, CodingKey {
        case value = "_0"
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Saved.self)
        guard container.allKeys.count == 1, let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: "not one tool this build has"))
        }
        func value<Value: Decodable>(_ type: Value.Type) throws -> Value {
            try container.nestedContainer(keyedBy: SavedValue.self, forKey: key).decode(type, forKey: .value)
        }
        switch key {
        case .ink: self = .ink(try value(InkKind.self))
        case .bucket: self = .bucket
        case .eraser: self = .eraser
        case .erase: self = .erase(try value(EraserMode.self))
        case .lasso, .askLasso: self = .lasso
        case .text: self = .text
        case .tape: self = .tape
        }
    }
}

/// What a binding does. The open list the settings offer: a new effect is a
/// case here and an arm in `resolve`, and nothing else in the editor moves.
package enum PencilEffect: Hashable, Codable, Sendable {
    /// Whatever the person chose for this gesture in the system's own
    /// Settings, as `SystemPencilAction` translates it.
    case followSystem
    case nothing
    /// Into the hand, whatever was in it.
    case select(PencilTool)
    /// A fixed pair: the second while the first is in hand, and the first
    /// from anything else. A lasso or a text box in between leaves the pair
    /// as it was, so the gesture never goes back to the lasso.
    case toggle(PencilTool, PencilTool)
    /// The system's "switch between the current tool and the eraser": the
    /// eraser, and from the eraser the tool it was taken up from.
    case eraserAndBack
    /// The tool held before the one in hand, whatever it was.
    case previousTool
    case undo
    case redo
    /// The next of the bar's swatches, round to the first.
    case nextColor
    /// The next of the three widths, round to the thinnest.
    case nextWidth
    /// The panel that sets the tool in hand: what it draws or types with.
    case toolSettings
    /// The color menu, for the tool in hand.
    case colorPalette
    /// The wheel of tools, round the tip.
    case wheel
}

/// The preferred action the person set for a gesture in the system's
/// Settings, under Apple Pencil, as this build reads it. A mirror of the
/// system's own values, so the resolution below is pure and testable with
/// no Pencil and no UI framework; the app translates at the edge.
package enum SystemPencilAction: Hashable, Sendable {
    /// No action, or Pencil gestures turned off in Accessibility.
    case ignore
    case switchEraser
    case switchPrevious
    case showColorPalette
    case showInkAttributes
    case showContextualPalette
    /// The system runs the shortcut the person picked; the app does nothing.
    case runSystemShortcut

    /// What following the system does here. Never `followSystem`, so a
    /// resolution recurses at most once.
    package var effect: PencilEffect {
        switch self {
        case .ignore, .runSystemShortcut: .nothing
        case .switchEraser: .eraserAndBack
        case .switchPrevious: .previousTool
        case .showColorPalette: .colorPalette
        case .showInkAttributes: .toolSettings
        // The system's contextual palette is a palette of tools at the tip.
        case .showContextualPalette: .wheel
        }
    }
}

/// A panel a binding opens or closes. The view that shows it decides which
/// it is for the tool in hand; the editor only asks.
package enum ToolPanel: Hashable, Sendable {
    /// The settings of the tool in hand.
    case toolSettings
    /// The colour tray.
    case colors
}

/// What the editor does about a gesture, once its effect has been read
/// against what is in hand. The editor applies it through the intentions
/// the bar uses, so the runtime hears a tool, never a gesture.
package enum PencilOutcome: Equatable, Sendable {
    case nothing
    case select(PencilTool)
    case color(ToolColor)
    case width(ToolWidth)
    case undo
    case redo
    /// Open the panel, or close it if it is open.
    case panel(ToolPanel)
    case wheel
}

/// What a binding is resolved against: the tool in hand, the one before it,
/// the bar's swatches for it, and what the system's Settings say.
package struct PencilContext: Equatable, Sendable {
    package var inHand: EditorTool
    /// Which of the bar's three widths the tool in hand sits on, which the
    /// palette says, since the widths are the person's.
    package var width: ToolWidth?
    /// Nil until the tab's first change of instrument.
    package var previous: PencilTool?
    /// The colors the bar shows for the tool in hand, in order.
    package var swatches: [ToolColor]
    package var system: SystemPencilAction

    package init(inHand: EditorTool, width: ToolWidth?, previous: PencilTool?, swatches: [ToolColor], system: SystemPencilAction) {
        self.inHand = inHand
        self.width = width
        self.previous = previous
        self.swatches = swatches
        self.system = system
    }
}

extension PencilEffect {
    /// The effect itself, with following the system read as what the system
    /// says.
    package func followed(_ system: SystemPencilAction) -> PencilEffect {
        self == .followSystem ? system.effect : self
    }

    /// The one place a binding is read: pure, so every effect is proven
    /// without a Pencil. An effect with nothing to act on is `.nothing`,
    /// never a fallback to another effect.
    package func resolve(in context: PencilContext) -> PencilOutcome {
        let hand = context.inHand
        switch self {
        case .followSystem:
            return context.system.effect.resolve(in: context)
        case .nothing:
            return .nothing
        case .select(let tool):
            return tool.isHeld(by: hand) ? .nothing : .select(tool)
        case .toggle(let first, let second):
            return first.isHeld(by: hand) ? .select(second) : .select(first)
        case .eraserAndBack:
            guard PencilTool.eraser.isHeld(by: hand) else { return .select(.eraser) }
            // A tab that opened on the eraser has held nothing before it.
            return context.previous.map(PencilOutcome.select) ?? .nothing
        case .previousTool:
            return context.previous.map(PencilOutcome.select) ?? .nothing
        case .undo:
            return .undo
        case .redo:
            return .redo
        case .nextColor:
            guard let color = hand.color, let first = context.swatches.first else { return .nothing }
            let next = context.swatches.firstIndex(of: color).map {
                context.swatches[(context.swatches.index(after: $0)) % context.swatches.count]
            } ?? first
            return next == color ? .nothing : .color(next)
        case .nextWidth:
            guard hand.takesWidth, let width = context.width, let index = ToolWidth.allCases.firstIndex(of: width) else { return .nothing }
            return .width(ToolWidth.allCases[(index + 1) % ToolWidth.allCases.count])
        case .toolSettings:
            return .panel(.toolSettings)
        case .colorPalette:
            return hand.color != nil ? .panel(.colors) : .nothing
        case .wheel:
            return .wheel
        }
    }
}

extension ToolPalette {
    /// The tool a binding names, built from the palette's slots as a tap on
    /// the bar builds it.
    package func tool(for target: PencilTool) -> EditorTool {
        switch target {
        case .ink(let kind): tool(for: kind)
        case .bucket: bucketTool
        case .eraser: eraserTool
        case .erase(let mode): .erase(eraser(for: mode))
        case .lasso: lassoTool
        case .text: textTool
        case .tape: tapeTool
        }
    }
}

// MARK: The preference

/// The bindings as one value, for the store.
///
/// A squeeze or a double tap absent from the map follows the system, which is
/// what every record kept before 2026-12-22 meant by it; the tip held still,
/// which no record had, is its Pencil's own default (`PencilBindings.effect`).
/// So a trigger joining a later build costs nobody the bindings they keep, and
/// neither does a field: one a record lacks is as it comes. Every other shape
/// is the synthesized decoder's: an effect this build does not have is a
/// record it cannot read, and the whole of it is the built-in.
package struct PencilBindingsRecord: Equatable, Sendable, Codable {
    package var effects: [PencilTrigger: PencilEffect]
    package var hand = WritingHand.right
    /// The Pencil the person says they have.
    package var chosenModel: PencilModel?
    /// The least Pencil that could have made the gestures so far.
    package var seenModel: PencilModel?
    package var wheel = WheelOptions.builtIn

    package init(effects: [PencilTrigger: PencilEffect]) {
        self.effects = effects
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        effects = try container.decode([PencilTrigger: PencilEffect].self, forKey: .effects)
        hand = try container.decodeIfPresent(WritingHand.self, forKey: .hand) ?? .right
        chosenModel = try container.decodeIfPresent(PencilModel.self, forKey: .chosenModel)
        seenModel = try container.decodeIfPresent(PencilModel.self, forKey: .seenModel)
        wheel = try container.decodeIfPresent(WheelOptions.self, forKey: .wheel) ?? .builtIn
    }

    /// What a first launch opens on, and what an unreadable preference
    /// falls back to.
    package static let builtIn = PencilBindingsRecord(effects: [.squeeze: .wheel, .doubleTap: .eraserAndBack])
}

/// Persistence for the bindings. `TNEditor` names it; the app conforms, as
/// it does for the palette.
package protocol PencilBindingsStore: Sendable {
    func load() -> PencilBindingsRecord?
    func save(_ record: PencilBindingsRecord)
}

/// Which effect each of the Pencil's own gestures has. One for the app,
/// shared by every tab, kept between launches.
///
/// One writer: the settings call `bind`, and the gesture reads
/// `effect(for:)` when it arrives. Nobody copies a binding.
@MainActor @Observable package final class PencilBindings {
    private(set) var record: PencilBindingsRecord {
        didSet {
            store.save(record)
            onChange?()
        }
    }

    /// Told after every change, for the editors' runtimes to hear whether a
    /// tip held still is anything.
    @ObservationIgnored package var onChange: (@MainActor () -> Void)?

    @ObservationIgnored private let store: any PencilBindingsStore

    package init(store: any PencilBindingsStore) {
        self.store = store
        self.record = store.load() ?? .builtIn
    }

    /// What goes to the person's other iPads: all but which Pencil this one
    /// has.
    package var carried: PencilBindingsRecord {
        var carried = record
        carried.chosenModel = nil
        carried.seenModel = nil
        return carried
    }

    /// Takes what another iPad set.
    package func adopt(_ carried: PencilBindingsRecord) {
        var next = carried
        next.chosenModel = record.chosenModel
        next.seenModel = record.seenModel
        if next != record { record = next }
    }

    /// The effect bound to `trigger`. A squeeze or a double tap the record
    /// does not name follows the system. A tip held still that nobody bound
    /// opens the wheel on a Pencil the person has said cannot squeeze, and
    /// does nothing otherwise: a rest before writing looks the same, so it is
    /// never on without their having seen it.
    package func effect(for trigger: PencilTrigger) -> PencilEffect {
        if let effect = record.effects[trigger] { return effect }
        switch trigger {
        case .squeeze, .doubleTap: return .followSystem
        case .holdStill: return record.chosenModel.map { $0.triggers.contains(.squeeze) } == false ? .wheel : .nothing
        }
    }

    /// One write, and none for an effect the trigger already has. Following
    /// the system is the trigger's absence.
    package func bind(_ trigger: PencilTrigger, to effect: PencilEffect) {
        guard self.effect(for: trigger) != effect else { return }
        record.effects[trigger] = effect == .followSystem ? nil : effect
    }

    /// The Pencil in use: the one the person named, or the least that could
    /// have made what it has made, or nil.
    package var model: PencilModel? { record.chosenModel ?? record.seenModel }

    /// The gestures to offer, which for a Pencil nothing is known of is all.
    package var triggers: [PencilTrigger] { model?.triggers ?? PencilModel.pro.triggers }

    package func choose(_ model: PencilModel) {
        if record.chosenModel != model { record.chosenModel = model }
    }

    /// A gesture came from the Pencil, which says something of which it is,
    /// until the person has.
    package func noticed(_ trigger: PencilTrigger) {
        let least: PencilModel? = switch trigger {
        case .squeeze: .pro
        case .doubleTap: record.seenModel ?? .second
        case .holdStill: record.seenModel
        }
        if record.chosenModel == nil, record.seenModel != least { record.seenModel = least }
    }

    package var hand: WritingHand {
        get { record.hand }
        set { if record.hand != newValue { record.hand = newValue } }
    }

    package var wheel: WheelOptions {
        get { record.wheel }
        set { if record.wheel != newValue { record.wheel = newValue } }
    }

    /// Every gesture and the wheel as they come. The Pencil and the hand are
    /// not gestures.
    package func reset() {
        var next = PencilBindingsRecord.builtIn
        next.hand = record.hand
        next.chosenModel = record.chosenModel
        next.seenModel = record.seenModel
        if next != record { record = next }
    }
}
