import Foundation
import TNAssistant
import TNCore
import TNEditor
import TNLibrary
import TNModel
import TNRender

/// One preference in `UserDefaults`: one `Codable` value under one key.
///
/// Each is built in `Workspace` under its key: the palette
/// (`tn.toolPalette`), the colors (`tn.colors`), the library view (`tn.libraryView`), the theme
/// choice (`tn.theme`), the pages' setting (`tn.pages`), draw and hold
/// (`tn.drawAndHold`), pen gestures (`tn.penGestures`), the Pencil's
/// bindings (`tn.pencil`), the assistant's model and pane
/// (`tn.assistant`), the editor's layout (`tn.editorChrome`), how it
/// is arranged (`tn.editorArrangement`), and page scrolling
/// (`tn.scrolling`), background removal (`tn.backgroundRemoval`), lasso
/// options (`tn.lasso`), the templates last used (`tn.templates`), how a
/// board is exported (`tn.export`), what a recording is transcribed as
/// (`tn.recording`), what fingers do on the page (`tn.fingerGestures`),
/// how Insert writes the date (`tn.dateStamp`), what handwriting is read
/// as and when (`tn.reading`), and when to be reminded to review
/// (`tn.reminder`), which of the iPad's calendars show (`tn.calendars`),
/// how long a locked notebook stays open (`tn.lock`), and whether the library
/// is in Spotlight (`tn.spotlight`).
/// `ContractStructureTests` holds the app to those keys.
///
/// This file writes preferences and never notebook or library state, and
/// that is the whole reason it may sit on `ContractStructureTests`'
/// `fileIOAllowlist`. The file I/O rule exists so durable document state has
/// one writer and a known write order; a preference has no integrity to
/// protect, no relationship to any other file, and losing it costs a tap.
/// `Docs/Contract.md`, *A preference is one value under one key*.
///
/// Every value is a record: a struct, or an enum with a payload. The
/// property list encoder refuses a value whose top is one string, number or
/// Boolean, and an enum backed by a string or a number is exactly that, so a
/// bare `PagesSetting` here trapped on its first save. `PagesRecord` is why.
/// `PreferenceRoundTripTests` saves and reads back every value of every
/// preference the app builds, through this encoder, and
/// `ContractStructureTests` ties that list to the app's.
struct PreferenceDefaults<Value: Codable>: Sendable {
    private let key: String

    // `UserDefaults` is thread-safe by documentation and unmarked in the
    // SDK, and the store protocols are `Sendable` because their owners hold
    // one. The unsafety is the SDK's annotation gap, not a shared mutable
    // value this type owns.
    private nonisolated(unsafe) let defaults: UserDefaults

    init(key: String, _ defaults: UserDefaults) {
        self.key = key
        self.defaults = defaults
    }

    /// `nil` when the key is absent or the bytes do not decode, so a
    /// hand-edited preference opens on its built-in default. Nothing is
    /// corrected in place: half a value read back disagrees with itself.
    func load() -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(Value.self, from: data)
    }

    func save(_ value: Value) {
        do {
            defaults.set(try Self.encoded(value), forKey: key)
        } catch {
            // Every preference is a record of enums, numbers, strings and
            // maps over closed sets, which encodes, so one that did not is a
            // programmer error, and the round trip in the tests is where it
            // shows. Dropping the write instead would be a preference that
            // forgets without ever saying so.
            TNPrecondition.fail("the preference \(key) could not be encoded: \(error)")
        }
    }

    /// The bytes `save` writes, or the encoder's refusal. Separate so a test
    /// can ask without trapping.
    static func encoded(_ value: Value) throws -> Data {
        try PropertyListEncoder().encode(value)
    }
}

extension PreferenceDefaults {
    /// Ink fixtures change tools while drawing. Keep their preset writes, and
    /// what they do to the colors, in the same isolated domain as the test
    /// library.
    init(key: String, testLibrary: UUID?) {
        guard let testLibrary else {
            self.init(key: key, .standard)
            return
        }
        let domain = "TuberNotes-Tests-\(testLibrary.uuidString)"
        guard let defaults = UserDefaults(suiteName: domain) else { TNPrecondition.fail("can't open test preferences") }
        self.init(key: key, defaults)
    }
}

/// The pages' setting as `tn.pages` keeps it: a record of one field, because
/// `PagesSetting` alone encodes as one string, which the encoder refuses at
/// the top of a property list.
struct PagesRecord: Codable, Equatable, Sendable {
    var setting: PagesSetting
}

/// How a board goes out, as `tn.export` keeps it, for the same reason.
struct BoardExportRecord: Codable, Equatable, Sendable {
    var style = BoardExportStyle.vector
}

/// How Insert writes the date, as `tn.dateStamp` keeps it, for the same reason.
struct DateStampRecord: Codable, Equatable, Sendable {
    var stamp: DateStamp
}

/// What fingers do on the page, as `tn.fingerGestures` keeps it.
///
/// It began as one switch, whether two fingers' tap undoes, and a record that
/// has no more than that still says what it did. Each of the others is there
/// only once it is not what it comes as.
struct FingerGestures: Codable, Equatable, Sendable {
    private var undoesByTap = true
    private var two: FingerTapEffect?
    private var three: FingerTapEffect?
    private var double: FingerDoubleTapEffect?

    init(_ taps: FingerTaps = .builtIn) { self.taps = taps }

    var taps: FingerTaps {
        get { FingerTaps(two: two ?? (undoesByTap ? .undo : .nothing), three: three ?? .editMenu, double: double ?? .typeHere) }
        set {
            undoesByTap = newValue.two == .undo
            two = newValue.two == .undo || newValue.two == .nothing ? nil : newValue.two
            three = newValue.three == .editMenu ? nil : newValue.three
            double = newValue.double == .typeHere ? nil : newValue.double
        }
    }
}

extension PreferenceDefaults: ToolPaletteStore where Value == ToolPaletteRecord {}
extension PreferenceDefaults: ColorStore where Value == ColorRecord {}
extension PreferenceDefaults: LibraryViewOptionsStore where Value == LibraryViewOptions {}
extension PreferenceDefaults: PencilBindingsStore where Value == PencilBindingsRecord {}
extension PreferenceDefaults: AskPreferencesStore where Value == AskPreferencesRecord {}


/// How the lasso takes things, and what a tip that touches during a squeeze
/// writes with, as `tn.lasso` keeps them. The second began as a lasso alone,
/// on or off and in one of its shapes, and a record that has no more than that
/// still says what it did.
struct LassoOptions: Codable, Equatable, Sendable {
    var sensitivity: LassoSensitivity = .off
    private var squeezeToLasso = true
    private var squeezeShape: LassoShape = .freehand
    private var squeezeTool: SqueezeTool?
    private var lineUp: Bool?

    /// What the tip writes with when it touches during a squeeze.
    var squeezed: SqueezeTool {
        get { squeezeTool ?? (squeezeToLasso ? (squeezeShape == .rectangle ? .boxLasso : .lasso) : .nothing) }
        set {
            squeezeToLasso = newValue == .lasso || newValue == .boxLasso
            if squeezeToLasso { squeezeShape = newValue == .boxLasso ? .rectangle : .freehand }
            squeezeTool = squeezeToLasso || newValue == .nothing ? nil : newValue
        }
    }

    /// Whether a dragged selection lines up with what is around it.
    var linesUp: Bool {
        get { lineUp ?? true }
        set { lineUp = newValue ? nil : false }
    }

    init(sensitivity: LassoSensitivity = .off, squeezed: SqueezeTool = .lasso, linesUp: Bool = true) {
        self.sensitivity = sensitivity
        self.lineUp = linesUp ? nil : false
        self.squeezed = squeezed
    }
}

/// The templates last put on a page, newest first. One is the same as
/// another when a person would call it the same, by its name and its color:
/// two dotted papers a point apart are one.
struct RecentTemplates: Codable, Equatable, Sendable {
    private(set) var templates: [PageTemplate] = []

    /// More than are shown, since the page being read can hold any of them.
    private static let kept = 6
    /// What is offered until enough have been used.
    private static let start: [TemplateStyle] = [.dotted, .squared, .ruledWide, .blank]

    mutating func use(_ template: PageTemplate) {
        templates.removeAll { Self.isSame($0, template) }
        templates.insert(template, at: 0)
        templates = Array(templates.prefix(Self.kept))
    }

    /// A saved template was changed, so what is offered is it as it is now,
    /// or was deleted, and is offered no more.
    mutating func replace(_ old: PageTemplate, with new: PageTemplate?) {
        guard let index = templates.firstIndex(where: { $0.undated == old.undated }) else { return }
        templates.remove(at: index)
        if let new, !templates.contains(new) { templates.insert(new, at: index) }
    }

    /// `current`, when the page being read has a template, then the ones
    /// last used, then the person's own, then the ones to start with, none
    /// twice.
    func offered(after current: PageTemplate?, saved: [PageTemplate] = [], count: Int) -> [PageTemplate] {
        var offered: [PageTemplate] = []
        for template in [current].compactMap(\.self) + templates + saved + Self.start.map(\.template)
        where offered.count < count && !offered.contains(where: { Self.isSame($0, template) }) {
            offered.append(template)
        }
        return offered
    }

    private static func isSame(_ one: PageTemplate, _ other: PageTemplate) -> Bool {
        guard let style = TemplateStyle(one) else { return one.undated == other.undated }
        return style == TemplateStyle(other) && one.color == other.color
    }
}
