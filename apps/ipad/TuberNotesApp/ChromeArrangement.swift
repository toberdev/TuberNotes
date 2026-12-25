import Foundation
import TNEditor
import TNModel

/// A control a person can place in the editor's chrome, or leave out, in the
/// toolbar's edit mode. The tabs are not one: they are the row's, at the end
/// of its leading capsule, and Classic's tab row is fixed by the design.
enum ChromeItem: String, Codable, CaseIterable, Sendable {
    case home, pages, undo, redo, ask, addPage, more
    case pen, bucket, highlighter, tape, eraser, lasso, ruler, zoomWindow, text, insert
    case widths, colours
    /// Beside the eraser while the notebook is presented (`over`), and in no
    /// arrangement: nobody places it, and it is gone when that ends.
    case laser

    /// Every control there is to place.
    static let allCases: [ChromeItem] = [
        .home, .pages, .undo, .redo, .ask, .addPage, .more,
        .pen, .bucket, .highlighter, .tape, .eraser, .lasso, .ruler, .zoomWindow, .text, .insert, .widths, .colours,
    ]

    /// What a control groups with. A divider stands between neighbours of
    /// two families, so the bar is divided where its kinds of control
    /// change, wherever a person has put them.
    enum Family {
        case navigation, history, page, tool, widths, colours
    }

    var family: Family {
        switch self {
        case .home, .pages: .navigation
        case .undo, .redo: .history
        case .ask, .addPage, .more: .page
        case .pen, .bucket, .highlighter, .tape, .eraser, .laser, .lasso, .ruler, .zoomWindow, .text, .insert: .tool
        case .widths: .widths
        case .colours: .colours
        }
    }

    /// Its name in the tray and to VoiceOver, the same words its control
    /// says.
    var title: String {
        switch self {
        case .home: "Home"
        case .pages: "Pages"
        case .undo: "Undo"
        case .redo: "Redo"
        case .ask: "Ask"
        case .addPage: "Add page"
        case .more: "More"
        case .pen: "Pen"
        case .bucket: "Paint bucket"
        case .highlighter: "Highlighter"
        case .tape: "Tape"
        case .eraser: "Eraser"
        case .laser: "Laser"
        case .lasso: "Lasso"
        case .ruler: "Ruler"
        case .zoomWindow: "Zoom window"
        case .text: "Text"
        case .insert: "Insert"
        case .widths: "Widths"
        case .colours: "Colors"
        }
    }

    /// Its glyph in the tray. On the bar it draws itself.
    var symbol: Icon {
        switch self {
        case .home: .home
        case .pages: .pages
        case .undo: .undo
        case .redo: .redo
        case .ask: .ask
        case .addPage: .plus
        case .more: .more
        case .pen: .fountainPen
        case .bucket: .paintBucket
        case .highlighter: .highlighter
        case .tape: .tape
        case .eraser: .eraser
        case .laser: .laser
        case .lasso: .lasso
        case .ruler: .ruler
        case .zoomWindow: .zoomWindow
        case .text: .text
        case .insert: .insert
        case .widths: .widths
        case .colours: .colors
        }
    }
}

/// Where a layout keeps a control. Each layout has its own places; the
/// tray is one of them, holding what is left out.
///
/// A key of a dictionary written as a property list, so the record reads as
/// a map from a place to its run (`CodingKeyRepresentable`).
enum ChromePlace: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    /// The top row's left capsule, before the tabs; Classic's tool row, at
    /// its leading end.
    case leading
    /// The toolbar: the capsule that is carried to the four slots; in
    /// Classic, the middle of the tool row.
    case toolbar
    /// Classic only: what sits with the toolbar in the tool row when the
    /// row has room for both, and otherwise floats in a capsule under the
    /// bars that is carried to the slots.
    case style
    /// The top row's right capsule; Classic's tool row, at its trailing end.
    case trailing
    /// Classic only: the capsule under the bars at the leading edge.
    case under
    /// What is left out, shown only in the edit mode.
    case tray

    /// Whether the controls here run down rather than across: the toolbar
    /// standing on a side.
    func isVertical(toolbar slot: ToolbarSlot, layout: EditorLayout) -> Bool {
        switch self {
        case .toolbar: layout == .topRow && slot.isVertical
        case .style: layout == .classic && slot.isVertical
        case .leading, .trailing, .under, .tray: false
        }
    }
}

/// One layout's controls: each place's, in order, the tray among them. A
/// control the layout offers is in exactly one place.
struct ChromePlacement: Codable, Equatable, Sendable {
    var places: [ChromePlace: [ChromeItem]]

    init(_ places: [ChromePlace: [ChromeItem]]) {
        self.places = places
    }

    func items(in place: ChromePlace) -> [ChromeItem] { places[place] ?? [] }

    func place(of item: ChromeItem) -> ChromePlace? {
        places.first { $0.value.contains(item) }?.key
    }

    /// Where `item` is in its place's run, if it is placed.
    func index(of item: ChromeItem) -> Int? {
        place(of: item).flatMap { items(in: $0).firstIndex(of: item) }
    }

    /// `item` taken from wherever it is and put at `index` in `place`, where
    /// `index` counts the run without it. The tray keeps the order the
    /// controls come in, so it takes no index.
    mutating func move(_ item: ChromeItem, to place: ChromePlace, at index: Int) {
        for key in places.keys { places[key]?.removeAll { $0 == item } }
        var run = places[place] ?? []
        if place == .tray {
            run.append(item)
            run.sort { $0.order < $1.order }
        } else {
            run.insert(item, at: min(max(index, 0), run.count))
        }
        places[place] = run
    }
}

extension ChromePlacement {
    private enum CodingKeys: String, CodingKey {
        case places
    }

    /// Controls the app no longer has. One in a kept arrangement is left
    /// out as it is read, so taking a control away costs nobody the rest.
    /// Any other name this build lacks is a record it cannot read.
    private static let retired: Set<String> = ["magicLasso"]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        places = try container.decode([ChromePlace: [String]].self, forKey: .places).mapValues { run in
            try run.filter { !Self.retired.contains($0) }.map { name in
                guard let item = ChromeItem(rawValue: name) else {
                    throw DecodingError.dataCorruptedError(forKey: .places, in: container, debugDescription: "no control is called \(name)")
                }
                return item
            }
        }
    }

    /// The laser on the bars, while there is one.
    enum Laser {
        case none, down, inHand
    }

    /// The same bars over a whiteboard, without the controls a board has
    /// nothing for, over a notebook open to read only, without the ones that
    /// would change it, and over one that is presented, with the laser. Never
    /// what is saved, and not what the edit mode shows.
    func over(_ isWhiteboard: Bool, isReading: Bool = false, laser: Laser = .none) -> ChromePlacement {
        guard isWhiteboard || isReading || laser != .none else { return self }
        var shown = self
        if laser != .none {
            // Beside the eraser, or at the end of the bar without one.
            let place = place(of: .eraser).flatMap { $0 == .tray ? nil : $0 } ?? .toolbar
            let at = items(in: place).firstIndex(of: .eraser).map { $0 + 1 } ?? items(in: place).count
            shown.places[place, default: []].insert(.laser, at: at)
        }
        return ChromePlacement(shown.places.mapValues { run in
            run.filter { item in
                // Reading, the colors are there for the laser alone.
                (!isWhiteboard || item.worksOnBoards) && (!isReading || item.worksWhileReading || item == .colours && laser == .inHand)
            }
        })
    }

    @MainActor func over(_ editor: EditorViewModel) -> ChromePlacement {
        over(editor.isWhiteboard, isReading: editor.isReading, laser: !editor.isPresenting ? .none : editor.isLaserOn ? .inHand : .down)
    }
}

extension ChromeItem {
    var worksOnBoards: Bool {
        switch self {
        case .ask, .addPage, .text: false
        case .home, .pages, .insert, .undo, .redo, .more, .pen, .bucket, .highlighter, .tape, .eraser, .laser, .lasso, .ruler, .zoomWindow, .widths, .colours: true
        }
    }

    /// Whether it has anything to do in a notebook open to read only.
    var worksWhileReading: Bool {
        switch self {
        case .home, .pages, .ask, .more, .laser: true
        case .undo, .redo, .addPage, .insert, .pen, .bucket, .highlighter, .tape, .eraser, .lasso, .ruler, .zoomWindow, .text, .widths, .colours: false
        }
    }

    /// Where it comes among the controls: the tray's order, and the beat it
    /// wiggles on.
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// How a person arranged the editor's chrome, in each layout: one
/// preference, under `tn.editorArrangement`, held by `Workspace`
/// (`Docs/Contract.md`, *A preference is one value under one key*). A key
/// of its own rather than a field of the layout's record, so arranging
/// costs nobody the layout they chose, and a record written before the
/// arrangement existed costs nothing.
struct EditorArrangement: Codable, Equatable, Sendable {
    var topRow: ChromePlacement
    var classic: ChromePlacement

    subscript(layout: EditorLayout) -> ChromePlacement {
        get {
            switch layout {
            case .topRow: topRow
            case .classic: classic
            }
        }
        set {
            switch layout {
            case .topRow: topRow = newValue
            case .classic: classic = newValue
            }
        }
    }

    /// The chrome as the design draws it (`Docs/Design/Macaron.md`): the top
    /// row's Home and Pages, the toolbar, undo, redo and Ask; Classic's Pages,
    /// undo and redo, the lassos first and then the pens, the widths and
    /// colours, Add page, Ask and More, with nothing under the bars. What each
    /// layout has no place for is in its tray: the top row reaches a page
    /// through Insert, and paint bucket is in the pen's menu. Tape, the ruler
    /// and the zoom window wait there for whoever wants them.
    static let builtIn = EditorArrangement(
        topRow: ChromePlacement([
            .leading: [.home, .pages],
            .toolbar: [.pen, .highlighter, .eraser, .lasso, .text, .insert, .widths, .colours],
            .trailing: [.undo, .redo, .ask],
            .tray: [.addPage, .more, .bucket, .tape, .ruler, .zoomWindow],
        ]),
        classic: ChromePlacement([
            .leading: [.pages, .undo, .redo],
            .toolbar: [.lasso, .pen, .highlighter, .eraser, .text, .insert],
            .style: [.widths, .colours],
            .trailing: [.addPage, .ask, .more],
            .under: [],
            .tray: [.bucket, .tape, .ruler, .zoomWindow],
        ])
    )

    /// The places a layout has.
    static func places(of layout: EditorLayout) -> [ChromePlace] {
        switch layout {
        case .topRow: [.leading, .toolbar, .trailing, .tray]
        case .classic: [.leading, .toolbar, .style, .trailing, .under, .tray]
        }
    }

    /// The controls a layout offers: every one in the top row, and in
    /// Classic every one but Home, which the tab row holds fixed.
    static func items(of layout: EditorLayout) -> [ChromeItem] {
        switch layout {
        case .topRow: ChromeItem.allCases
        case .classic: ChromeItem.allCases.filter { $0 != .home }
        }
    }

    /// Whether a control may go to the tray in a layout: all but the top
    /// row's Home, which is the only way back to the library from it.
    static func canLeaveOut(_ item: ChromeItem, in layout: EditorLayout) -> Bool {
        !(layout == .topRow && item == .home)
    }

    /// Where a tap in the tray puts `item` back: its place in the built-in,
    /// before the first control there that comes after it in the built-in.
    /// A control the built-in leaves out goes at the end of the trailing
    /// end, with the page's other actions, but for paint bucket, which goes
    /// after the pen, tape, which goes after the highlighter, and the ruler
    /// and the zoom window, which go after the lasso.
    static func putBack(_ item: ChromeItem, in placement: ChromePlacement, layout: EditorLayout) -> (ChromePlace, Int) {
        let builtIn = Self.builtIn[layout]
        let before: ChromeItem? = switch item {
        case .bucket: .pen
        case .tape: .highlighter
        case .ruler, .zoomWindow: .lasso
        default: nil
        }
        if let before, let place = placement.place(of: before), place != .tray, let index = placement.index(of: before) {
            return (place, index + 1)
        }
        guard let home = builtIn.place(of: item), home != .tray else {
            return (.trailing, placement.items(in: .trailing).count)
        }
        let after = builtIn.items(in: home).drop { $0 != item }.dropFirst()
        let run = placement.items(in: home).filter { $0 != item }
        return (home, run.firstIndex { after.contains($0) } ?? run.count)
    }

    /// Whether every layout's placement is one this build draws: only its
    /// own places, only controls it offers, none twice, and Home on the
    /// top row. A record that fails this was written by hand or by another
    /// build, and is read as unreadable, whole.
    var isValid: Bool {
        EditorLayout.allCases.allSatisfy { layout in
            let placement = self[layout]
            let allowed = Set(Self.places(of: layout))
            guard Set(placement.places.keys).isSubset(of: allowed) else { return false }
            let placed = placement.places.values.flatMap { $0 }
            guard Set(placed).count == placed.count, Set(placed).isSubset(of: Set(Self.items(of: layout))) else { return false }
            return Self.items(of: layout).allSatisfy { Self.canLeaveOut($0, in: layout) || !placement.items(in: .tray).contains($0) }
        }
    }

    /// The record with every control a layout offers placed: one the record
    /// places nowhere, as a control joining a later build is, goes where the
    /// built-in puts it, at the end of that place. The controls are an open
    /// set, as the palette's kinds are, and one joining must not cost a
    /// person the arrangement they keep.
    var placingEveryItem: EditorArrangement {
        var whole = self
        for layout in EditorLayout.allCases {
            for item in Self.items(of: layout) where whole[layout].place(of: item) == nil {
                let home = Self.builtIn[layout].place(of: item) ?? .tray
                whole[layout].move(item, to: home, at: .max)
            }
        }
        return whole
    }
}
