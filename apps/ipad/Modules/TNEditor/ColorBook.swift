import Foundation
import Observation
import TNCore
import TNModel

/// Persistence for the palettes. `TNEditor` names it; the app conforms, as it
/// does to `ToolPaletteStore`.
package protocol ColorStore: Sendable {
    func load() -> ColorRecord?
    func save(_ record: ColorRecord)
}

/// The palettes and the toolbar's colors, one set for every tool that has a
/// color (`Docs/Contract.md`, *The palettes are the person's, and every tool
/// draws from them*). One writer: views read it and call its methods, and each
/// call that changes anything is one write.
@MainActor @Observable package final class ColorBook {
    /// Where a color can be.
    package enum Place: Hashable, Sendable {
        case toolbar
        case palette(ColorPalette.ID)
    }

    /// A row on the toolbar of every size the app has.
    package nonisolated static let mostOnToolbar = 7

    package private(set) var record: ColorRecord {
        didSet {
            guard record != oldValue else { return }
            store?.save(record)
            onChange?()
        }
    }

    @ObservationIgnored private let store: (any ColorStore)?
    /// The open editors are told, whose canvases were told the colors.
    @ObservationIgnored package var onChange: (@MainActor () -> Void)?

    /// The colors as they were kept, or, the first time, as `tools` had them.
    /// With no store they are Everyday's, and in memory.
    package init(store: (any ColorStore)? = nil, carrying tools: ToolPaletteRecord? = nil, choice: ThemeChoice = .system) {
        self.store = store
        if let kept = store?.load(), kept.isValid {
            record = kept
        } else if let carried = tools.flatMap({ ColorRecord.carried(from: $0, choice: choice) }) {
            record = carried
            store?.save(carried)
        } else {
            record = ColorRecord()
        }
    }

    /// Takes what another iPad set, or an undo puts back, all of it or none.
    @discardableResult package func adopt(_ next: ColorRecord) -> Bool {
        guard next.isValid else { return false }
        record = next
        return true
    }

    // MARK: What is on offer

    package var palettes: [ColorPalette] { record.palettes ?? [.everyday] }
    package var toolbar: [PaletteColor] { record.toolbar ?? ColorPalette.onToolbar }

    package func palette(_ id: ColorPalette.ID) -> ColorPalette? { palettes.first { $0.id == id } }

    package func colors(in place: Place) -> [PaletteColor] {
        switch place {
        case .toolbar: toolbar
        case .palette(let id): palette(id)?.colors ?? []
        }
    }

    package func isOnToolbar(_ color: ToolColor) -> Bool { toolbar.contains { $0.color == color } }
    package func isInPalette(_ color: ToolColor) -> Bool { palettes.contains { $0.holds(color) } }

    /// Whether the toolbar is this palette's colors, as Put on toolbar would
    /// leave it.
    package func isOnToolbar(_ palette: ColorPalette) -> Bool {
        !palette.colors.isEmpty && toolbar.map(\.color) == palette.colors.prefix(Self.mostOnToolbar).map(\.color)
    }

    /// What the bar over the keyboard offers. A color with no name of its own is
    /// called by its place.
    package var forTyping: TypingColors {
        func named(_ colors: [PaletteColor]) -> [NamedColor] {
            colors.enumerated().map { NamedColor(name: $1.color.name ?? "Color \($0 + 1)", color: $1.color.rgba) }
        }
        return TypingColors(toolbar: named(toolbar), palettes: palettes.map { TypingColors.Palette(name: $0.name, colors: named($0.colors)) })
    }

    // MARK: As the highlighter lays them

    /// The highlight a person set for a color, or nil for the automatic one.
    package func ownHighlight(of color: ToolColor) -> ToolColor? {
        (toolbar + palettes.flatMap(\.colors)).first { $0.color == color && $0.highlight != nil }?.highlight
    }

    /// What the highlighter lays for a color.
    package func highlight(of color: ToolColor) -> ToolColor {
        ownHighlight(of: color) ?? ToolColor(rgba: InkEngine.highlight(color.rgba))
    }

    /// A color for ink, and what the highlighter lays for it.
    package func laid(_ color: ToolColor) -> SelectionColor { SelectionColor(ink: color.rgba, highlight: highlight(of: color).rgba) }

    /// `tool` in the color it lays. The one place a highlight's color is
    /// worked out for the page, so it is worked out once.
    package func laid(_ tool: EditorTool) -> EditorTool {
        guard case .ink(.highlighter, var preset) = tool else { return tool }
        preset.color = highlight(of: preset.color)
        return .ink(.highlighter, preset)
    }

    /// A color as `tool` shows it on `page`: a highlight as it lies on white
    /// paper, whichever page is up, and tape as it is.
    package func shown(_ color: ToolColor, by tool: EditorTool, on page: PageAppearance) -> ToolColor {
        if case .ink(.highlighter, _) = tool { return highlightShown(color) }
        return tool.isTape ? color : ToolColor(rgba: page.draws(color.rgba))
    }

    package func highlightShown(_ color: ToolColor) -> ToolColor { Self.onWhite(highlight(of: color)) }

    /// What the highlighter's ink looks like on white paper.
    package static func onWhite(_ laid: ToolColor) -> ToolColor {
        ToolColor(rgba: Theme.mix(laid.rgba, toward: .white, 1 - PenKind.highlighterOpacity))
    }

    /// The highlighter's version of a color, wherever the color is; nil for
    /// the automatic one.
    package func setHighlight(_ highlight: ToolColor?, of color: ToolColor) {
        var next = record
        func set(_ colors: inout [PaletteColor]) {
            for n in colors.indices where colors[n].color == color { colors[n].highlight = highlight }
        }
        if isOnToolbar(color) { edit(&next.toolbar, or: toolbar, set) }
        if isInPalette(color) { edit(&next.palettes, or: palettes) { palettes in palettes.indices.forEach { set(&palettes[$0].colors) } } }
        record = next
    }

    // MARK: Palettes

    /// `name`, or the first of "name 2", "name 3" nothing else is called.
    package nonisolated static func free(_ name: String, among names: [String]) -> String {
        guard names.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !names.contains($0) }!
    }

    @discardableResult package func addPalette(named name: String, _ colors: [ToolColor] = []) -> ColorPalette {
        var seen: Set<ToolColor> = []
        let made = ColorPalette(
            name: Self.free(name, among: palettes.map(\.name)), colors: colors.filter { seen.insert($0).inserted }.map(entry)
        )
        change { $0.append(made) }
        return made
    }

    /// Named as typed, less the space round it. An empty name is no name, and
    /// the palette keeps the one it has.
    package func rename(_ id: ColorPalette.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change(id) { $0.name = name }
    }

    package func removePalette(_ id: ColorPalette.ID) { change { $0.removeAll { $0.id == id } } }

    // MARK: A color's places

    /// The color as it is kept somewhere already, so its highlight comes with
    /// it.
    private func entry(_ color: ToolColor) -> PaletteColor { PaletteColor(color, highlight: ownHighlight(of: color)) }

    /// Puts `color` in a palette, at its end or before what is `at`. One that
    /// is there already moves there, or stays when it has nowhere to go.
    package func add(_ color: ToolColor, to id: ColorPalette.ID, at index: Int? = nil) {
        let entry = entry(color)
        change(id) { Self.put(entry, into: &$0.colors, at: index) }
    }

    /// Carries `color` from one palette into another, or along its own. A
    /// palette that has it already keeps the one it has, and so does the one it
    /// came from: a color is never lost by being put down.
    package func move(_ color: ToolColor, from: ColorPalette.ID, to id: ColorPalette.ID, at index: Int?) {
        guard from == id || palette(id)?.holds(color) == false else { return }
        let entry = entry(color)
        change { palettes in
            for n in palettes.indices {
                if palettes[n].id == id {
                    Self.put(entry, into: &palettes[n].colors, at: index)
                } else if palettes[n].id == from {
                    palettes[n].colors.removeAll { $0.color == color }
                }
            }
        }
    }

    package func remove(_ color: ToolColor, from id: ColorPalette.ID) { change(id) { $0.colors.removeAll { $0.color == color } } }

    /// One color for another, in its place. In a palette, the toolbar's goes
    /// with it. Where the new one is already, there is one of it.
    package func replace(_ color: ToolColor, with next: ToolColor, in place: Place) {
        guard next != color else { return }
        // A highlight a person set stays with the color through a change of it.
        let made = PaletteColor(next, highlight: ownHighlight(of: next) ?? ownHighlight(of: color))
        func swap(_ colors: inout [PaletteColor]) {
            guard let at = colors.firstIndex(where: { $0.color == color }) else { return }
            colors[at] = made
            for n in colors.indices.reversed() where n != at && colors[n].color == next { colors.remove(at: n) }
        }
        var change = record
        if case .palette(let id) = place {
            edit(&change.palettes, or: palettes) { palettes in
                for n in palettes.indices where palettes[n].id == id { swap(&palettes[n].colors) }
            }
        }
        if isOnToolbar(color) { edit(&change.toolbar, or: toolbar, swap) }
        record = change
    }

    // MARK: The toolbar

    package var hasRoomOnToolbar: Bool { toolbar.count < Self.mostOnToolbar }

    /// Puts `color` on the toolbar, or moves it along it. False when there is
    /// no room for another.
    @discardableResult package func putOnToolbar(_ color: ToolColor, at index: Int? = nil) -> Bool {
        guard isOnToolbar(color) || hasRoomOnToolbar else { return false }
        let entry = entry(color)
        edit(&record.toolbar, or: toolbar) { Self.put(entry, into: &$0, at: index) }
        return true
    }

    /// Takes `color` off the toolbar. One no palette has goes into the first of
    /// them, or a new one, whose name is the answer.
    @discardableResult package func takeOffToolbar(_ color: ToolColor) -> String? {
        var next = record
        let kept = keep(toolbar.filter { $0.color == color }, in: &next)
        edit(&next.toolbar, or: toolbar) { $0.removeAll { $0.color == color } }
        record = next
        return kept
    }

    /// Makes the toolbar this palette's first seven. What was there and is in
    /// no palette is kept, as `takeOffToolbar` keeps it.
    @discardableResult package func putOnToolbar(_ id: ColorPalette.ID) -> String? {
        guard let palette = palette(id), !palette.colors.isEmpty else { return nil }
        var next = record
        let kept = keep(toolbar.filter { !palette.holds($0.color) }, in: &next)
        next.toolbar = Array(palette.colors.prefix(Self.mostOnToolbar))
        record = next
        return kept
    }

    private func keep(_ leaving: [PaletteColor], in next: inout ColorRecord) -> String? {
        let loose = leaving.filter { !isInPalette($0.color) }
        guard !loose.isEmpty else { return nil }
        var name = ""
        edit(&next.palettes, or: palettes) { palettes in
            if palettes.isEmpty { palettes.append(ColorPalette(name: "Toolbar")) }
            palettes[0].colors += loose
            name = palettes[0].name
        }
        return name
    }

    // MARK: Changing it

    private static func put(_ color: PaletteColor, into colors: inout [PaletteColor], at index: Int?) {
        let old = colors.firstIndex { $0.color == color.color }
        if old != nil, index == nil { return }
        if let old { colors.remove(at: old) }
        colors.insert(color, at: min(index ?? colors.count, colors.count))
    }

    /// Changes a value the record may lack, whose seed is `seed`: writing it
    /// down is what a first change does, and one that comes to nothing leaves
    /// the seed a seed.
    private func edit<Value: Equatable>(_ value: inout Value?, or seed: Value, _ change: (inout Value) -> Void) {
        var next = value ?? seed
        change(&next)
        if next != (value ?? seed) { value = next }
    }

    private func change(_ change: (inout [ColorPalette]) -> Void) { edit(&record.palettes, or: palettes, change) }

    private func change(_ id: ColorPalette.ID, _ change: (inout ColorPalette) -> Void) {
        self.change { palettes in
            guard let at = palettes.firstIndex(where: { $0.id == id }) else { return }
            change(&palettes[at])
        }
    }
}
