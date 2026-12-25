import TNCore
import TNModel
import UIKit

/// The live text box: a `UITextView` over the composite for the session's
/// duration, framed in page space at the layer's rect with no inset, so it
/// wraps where `TextTypesetting.draw` wraps.
///
/// TextKit 1, deliberately: its `NSLayoutManager` breaks lines and places
/// baselines the way `CTFramesetter` does for these fonts, and TextKit 2's
/// fragment rounding is the one known divergence between the two engines.
/// `TuberNotesTests/TextFidelityTests` is the evidence either way.
///
/// The Pencil writes into the box: Scribble is UIKit's text system, so what
/// it inserts goes through the storage the way a keystroke does and reaches
/// `committedLayer` unchanged. Scribble's own scratch-out inside the box is
/// Scribble's; it never becomes ink, because the drawing gesture is off
/// whenever the text tool is in hand (`PageCanvasController.apply(tool:)`),
/// so the notebook's stroke gestures never see it either.
@MainActor
final class TextEditingView: UITextView, UITextViewDelegate, UIScribbleInteractionDelegate, UIGestureRecognizerDelegate {
    /// What the caret types with where no run is under it. Opening a box
    /// takes its last run's style, else the tool's.
    private(set) var typingStyle: TextStyle
    private(set) var alignment: TextAlignment
    /// The page's appearance, which every run is drawn in. The runs keep
    /// their day colours under `TextTypesetting.styleKey`, so the commit
    /// reads back what was kept, never what is on screen.
    private(set) var appearance: PageAppearance
    let mode: TextMode
    private let spacing: Double?
    /// The width follows the words until a side is dragged.
    private(set) var hugs: Bool
    /// The style of body text here: what a heading's size is counted from.
    private let bodyStyle: TextStyle
    private let geometry: PageGeometry
    /// The text as it was opened: what is committed when nothing changed.
    private let opened: TextLayer
    /// The bar over the keyboard.
    var bar: UIView?
    override var inputAccessoryView: UIView? {
        get { bar }
        set { bar = newValue }
    }

    /// The caret moved, by typing or by a tap: the canvas keeps it clear of
    /// the docked keyboard.
    var onCaretMove: (() -> Void)?
    /// What the bar shows changed: the caret moved, or a style did.
    var onStyleChange: (() -> Void)?
    /// The page's own column grew, or shrank, by `distance` above `y`, in
    /// page points: what is below there moves as far. The answer is how low
    /// the column may go now.
    var onMakeRoom: ((_ y: CGFloat, _ distance: CGFloat) -> CGFloat?)?
    /// How low that is, in page points: the page's own foot until something
    /// on it has no room left to move.
    private lazy var foot = CGFloat(geometry.textFoot)
    /// It reached the page's foot. True when the next page took `rest`, with
    /// the caret if there is a place for it in there.
    var onRunOver: ((_ rest: TextPassage, _ caret: Int?) -> Bool)?
    /// The caret went to the next page.
    var onLeave: (() -> Void)?

    /// How tall the sticky note it is on is, in the note's points, which this
    /// box is framed in then. Nil for text of the page's own.
    private var paperHeight: CGFloat?
    /// How far from that height's foot the words stay.
    private let paperFoot: CGFloat
    /// Tab was pressed in a cell of a table, or Tab with Shift: on to the cell
    /// so many after it. Nil where Tab is typed.
    var onStep: (@MainActor (Int) -> Void)?
    /// What the words are in the middle of, in a shape or on an arrow.
    private let middle: TextEditStart.Paper.Middle?

    let leadingRecognizer = UIPanGestureRecognizer()
    let trailingRecognizer = UIPanGestureRecognizer()
    private lazy var tickTap = UITapGestureRecognizer(target: self, action: #selector(handleTick(_:)))

    private let leadingGrip = TextGrip(), trailingGrip = TextGrip()
    private let edges = UIView()
    private let marks = TextMarksView()
    /// The paragraph whose Markdown marks are showing: the caret's.
    private var openParagraph: NSRange? {
        didSet { hider.open = openParagraph }
    }
    private let hider = MarkHider()
    /// True while this view edits its own text, so what it does is not
    /// taken for typing.
    private var isSettling = false
    /// The narrowest a drag may make the box: its longest word.
    private var narrowest: CGFloat = 0

    init(
        text: TextLayer, typing: TextStyle, theme: Theme, appearance: PageAppearance, geometry: PageGeometry = .letter, paper: TextEditStart.Paper? = nil
    ) {
        paperHeight = paper.map { CGFloat($0.height) }
        middle = paper?.middle
        paperFoot = CGFloat(paper?.foot ?? 0)
        self.typingStyle = text.runs.last?.style.unlinked ?? typing
        self.bodyStyle = Self.bodyStyle(of: text) ?? typing
        self.opened = text
        self.alignment = text.alignment
        self.appearance = appearance
        self.mode = text.mode
        self.spacing = text.spacing
        self.hugs = text.hugs
        self.geometry = geometry
        // A TextKit 1 stack built by hand: the designated initializer is the
        // one that takes a container, and a container with an NSLayoutManager
        // is what selects TextKit 1.
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        // The line box is the builder's, whole points, no font leading; the
        // renderer places its lines by the same rule (`TextTypesetting`).
        layoutManager.usesFontLeading = false
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: text.rect.width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        super.init(
            frame: CGRect(x: text.rect.x, y: text.rect.y, width: text.rect.width, height: text.rect.height),
            textContainer: container
        )
        if text.mode == .markdown { layoutManager.delegate = hider }
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        isScrollEnabled = false
        backgroundColor = .clear
        clipsToBounds = false
        attributedText = TextTypesetting.typed(text, appearance: appearance)
        delegate = self
        setTyping(typingStyle, kind: mode == .markdown ? .body : text.paragraphs.last ?? .body)
        // Explicit, not `.default`: a box is prose, and the setting is what
        // the hosted test reads.
        spellCheckingType = .yes
        autocorrectionType = .yes
        // The bar is ours; the system's row above the keyboard keeps its
        // suggestions and drops the buttons the bar already has.
        inputAssistantItem.leadingBarButtonGroups = []
        inputAssistantItem.trailingBarButtonGroups = []
        // A dash or a quote is what was typed: Markdown's marks are read.
        if mode == .markdown {
            smartDashesType = .no
            smartQuotesType = .no
        }
        addInteraction(UIScribbleInteraction(delegate: self))

        marks.owner = self
        marks.isUserInteractionEnabled = false
        marks.backgroundColor = .clear
        marks.contentMode = .redraw
        insertSubview(marks, at: 0)
        edges.isUserInteractionEnabled = false
        edges.layer.borderWidth = 1
        edges.alpha = 0
        addSubview(edges)
        for (grip, recognizer) in [(leadingGrip, leadingRecognizer), (trailingGrip, trailingRecognizer)] {
            // The page's own column is as wide as its margins say, a note's as
            // its paper, and a text with no words has nothing to wrap.
            grip.isHidden = mode == .page || text.runs.isEmpty || paperHeight != nil
            grip.addGestureRecognizer(recognizer)
            recognizer.addTarget(self, action: #selector(handleSide(_:)))
            addSubview(grip)
        }
        leadingGrip.accessibilityLabel = "Left side"
        trailingGrip.accessibilityLabel = "Right side"
        tickTap.delegate = self
        addGestureRecognizer(tickTap)
        apply(theme)
        if text.runs.isEmpty || hugs || paperHeight != nil { fit() }
        laid = heights()
    }

    /// The style of the first paragraph that is not set larger or smaller.
    private static func bodyStyle(of text: TextLayer) -> TextStyle? {
        guard !text.runs.isEmpty else { return nil }
        let string = text.string as NSString, passage = text.mode == .markdown ? nil : text.passage
        let ranges = TextTypesetting.paragraphRanges(of: string)
        guard let body = zip(ranges, passage?.paragraphs ?? Array(repeating: .body, count: ranges.count)).first(where: { !isSized($0.1) && $0.0.length > 0 }) else { return nil }
        var location = 0
        for run in text.runs {
            location += run.string.utf16.count
            if location > body.0.location { return run.style }
        }
        return nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TextEditingView is created in code only")
    }

    /// The caret, the sides and their handles are the theme's accent, as the
    /// lasso's frame is, and follow a theme change while the box is open.
    func apply(_ theme: Theme) {
        let accent = theme.accent.uiColor
        tintColor = accent
        edges.layer.borderColor = accent.cgColor
        leadingGrip.color = accent
        trailingGrip.color = accent
    }

    /// The page turned light or dark under the open box: the words are
    /// drawn again in its colours, and nothing they keep changes.
    func apply(_ appearance: PageAppearance) {
        guard appearance != self.appearance else { return }
        self.appearance = appearance
        TextTypesetting.recolor(textStorage, appearance: appearance)
        setTyping(typingStyle, kind: typingKind)
        marks.setNeedsDisplay()
    }

    /// A font came or went: the words are set again in what there is now.
    func reface() {
        TextTypesetting.reface(textStorage)
        setTyping(typingStyle, kind: typingKind)
        settle()
        flow()
        marks.setNeedsDisplay()
    }

    /// The handles stay the size of a fingertip at every zoom.
    func setZoom(_ zoom: CGFloat) {
        for grip in [leadingGrip, trailingGrip] { grip.transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom) }
        edges.layer.borderWidth = 1 / zoom
        setNeedsLayout()
    }

    #if DEBUG
    /// The fidelity test snapshots the text alone; the handles are not part
    /// of what the renderer draws.
    func hideChromeForTesting() {
        leadingGrip.isHidden = true
        trailingGrip.isHidden = true
        openParagraph = nil
        showMarks(of: nil)
    }
    #endif

    /// One line of the typing style: the floor for the height.
    var lineHeight: CGFloat {
        let natural = TextTypesetting.lineHeight(of: typingStyle)
        guard let spacing else { return CGFloat(natural) }
        return TextTypesetting.ruled(CGFloat(natural), spacing: spacing)
    }

    /// The whole value, as the notebook stores it. Runs are not merged here;
    /// the notebook merges.
    var committedLayer: TextLayer {
        let text = TextLayer(
            rect: PageRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
            runs: TextTypesetting.runs(of: textStorage, typing: typingStyle),
            alignment: alignment, mode: mode,
            paragraphs: mode == .markdown ? [] : TextTypesetting.paragraphs(of: textStorage, last: lastKind),
            spacing: spacing, hugs: hugs
        )
        // Opened and left as it was, it is what it was: a rect measured
        // again would be an edit nobody made.
        let same = TextRun.merging(text.runs) == TextRun.merging(opened.runs) && text.paragraphs == opened.paragraphs
            && text.alignment == opened.alignment && (hugs || frame.width == opened.rect.width) && hugs == opened.hugs
        return same ? opened : text
    }

    /// What an empty last paragraph is: the caret knows, if it is there.
    private var lastKind: TextParagraph { selectedRange.location == textStorage.length ? typingKind : .body }

    /// The style the next text should begin in: the caret's, without what a
    /// heading adds, or a highlight or a link, which are these words' own.
    var plainStyle: TextStyle {
        let style = shownStyle.unlinked.highlighted(nil)
        return Self.isSized(shownKind) ? style.with(size: bodyStyle.size, bold: false) : style
    }

    // MARK: - What the caret types

    /// The paragraph the caret types in is this, when nothing has been typed
    /// in it to say so.
    private(set) var typingKind: TextParagraph = .body

    private func setTyping(_ style: TextStyle, kind: TextParagraph) {
        typingStyle = style
        typingKind = kind
        var attributes = TextTypesetting.attributes(for: style, alignment: alignment, appearance: appearance)
        let sample = NSMutableAttributedString(string: " ", attributes: attributes)
        if kind != .body { sample.addAttribute(TextTypesetting.paragraphKey, value: kind, range: NSRange(location: 0, length: 1)) }
        TextTypesetting.restateParagraphs(in: sample, alignment: alignment, spacing: spacing)
        attributes = sample.attributes(at: 0, effectiveRange: nil)
        typingAttributes = attributes
    }

    /// The style and the paragraph under the caret or at the start of what
    /// is selected: what the bar shows.
    var shownStyle: TextStyle {
        guard selectedRange.length > 0 else { return typingStyle }
        return textStorage.attribute(TextTypesetting.styleKey, at: selectedRange.location, effectiveRange: nil) as? TextStyle ?? typingStyle
    }

    var shownKind: TextParagraph { kind(at: caretParagraph) }

    private var text16: NSString { textStorage.string as NSString }

    /// The caret's paragraph, its line end included.
    private var caretParagraph: NSRange {
        text16.paragraphRange(for: NSRange(location: selectedRange.location, length: 0))
    }

    private func kind(at paragraph: NSRange) -> TextParagraph {
        guard paragraph.length > 0 else { return typingKind }
        return textStorage.attribute(TextTypesetting.paragraphKey, at: paragraph.location, effectiveRange: nil) as? TextParagraph ?? .body
    }

    /// A paragraph's words, without its line end.
    private func words(of paragraph: NSRange) -> String {
        text16.substring(with: paragraph).trimmingCharacters(in: .newlines)
    }

    // MARK: - Links

    /// The words Link is about: those selected, or the whole of the link the
    /// caret is in, or else the word. Nil with the caret by neither.
    var linkRange: NSRange? {
        if selectedRange.length > 0 { return selectedRange }
        let caret = selectedRange.location, end = textStorage.length
        guard end > 0 else { return nil }
        func link(at place: Int) -> String? {
            guard place >= 0, place < end else { return nil }
            return (textStorage.attribute(TextTypesetting.styleKey, at: place, effectiveRange: nil) as? TextStyle)?.link
        }
        if let own = link(at: caret) ?? link(at: caret - 1) {
            var from = link(at: caret) == own ? caret : caret - 1, to = from
            while link(at: from - 1) == own { from -= 1 }
            while link(at: to + 1) == own { to += 1 }
            return NSRange(location: from, length: to + 1 - from)
        }
        let space = CharacterSet.whitespacesAndNewlines
        func isSpace(_ place: Int) -> Bool { UnicodeScalar(text16.character(at: place)).map(space.contains) ?? false }
        var from = caret, to = caret
        while from > 0, !isSpace(from - 1) { from -= 1 }
        while to < end, !isSpace(to) { to += 1 }
        return to > from ? NSRange(location: from, length: to - from) : nil
    }

    /// The address those words have, or the first they have.
    var linkHeld: String? {
        guard let range = linkRange else { return nil }
        var held: String?
        textStorage.enumerateAttribute(TextTypesetting.styleKey, in: range) { value, _, stop in
            held = (value as? TextStyle)?.link
            stop.pointee = ObjCBool(held != nil)
        }
        return held
    }

    /// Takes the keyboard's pending correction of the word being typed now,
    /// as any press on a key would. Left to when the keyboard goes, it would
    /// change the words after their place was noted.
    func settleCorrection() {
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.selectionDidChange(self)
    }

    /// Where `range` is in the box: its first line, or the caret's place.
    func place(of range: NSRange) -> CGRect {
        guard let words = textRange(range) else { return bounds }
        let first = firstRect(for: words)
        return first.isNull || first.isInfinite || first.isEmpty ? caretRect(for: words.end) : first
    }

    /// An address pasted over words that are none makes them open it, as one
    /// step the box's undo takes back. Anything else is pasted.
    override func paste(_ sender: Any?) {
        let board = UIPasteboard.general
        if selectedRange.length > 0, board.hasStrings || board.hasURLs, let copied = board.string ?? board.url?.absoluteString {
            if linkSelection(to: copied) { return }
        }
        super.paste(sender)
    }

    /// Whether `copied` was an address and the words selected took it.
    func linkSelection(to copied: String) -> Bool {
        guard selectedRange.length > 0, let address = WebAddress(copied), address.url.absoluteString.utf16.count <= TextRun.maximumLink,
              WebAddress(typed: text16.substring(with: selectedRange)) == nil
        else { return false }
        perform(.link(address.url.absoluteString))
        return true
    }

    // MARK: - Styling

    /// The tool's own style: the selection takes it whole, else what the
    /// caret types next. The alignment is the box's, so it applies to every
    /// paragraph regardless.
    func applyStyle(_ style: TextStyle, alignment: TextAlignment) {
        self.alignment = alignment
        if selectedRange.length > 0 { edit(selectedRange) { style.keeping($0) } }
        setTyping(style.keeping(typingStyle), kind: typingKind)
        settle()
    }

    /// One choice from the bar. A size, a font or a color goes to the words
    /// selected, or to the whole paragraph the caret is in and what is typed
    /// next; bold, italic, underline and a highlight to the words selected, or
    /// to what is typed next.
    func perform(_ action: TextAction) {
        switch action {
        case .font(let font): restyle(line: true) { $0.with(font: font) }
        case .color(let color): restyle(line: true) { $0.with(color: color) }
        case .step(let points): restyle(line: true) { $0.with(size: min(TextAction.sizes.upperBound, max(TextAction.sizes.lowerBound, $0.size.rounded() + points))) }
        case .bold:
            if mode == .markdown { wrap(in: "**") } else { let on = !shownStyle.bold; restyle(line: false) { $0.with(bold: on) } }
        case .italic:
            if mode == .markdown { wrap(in: "*") } else { let on = !shownStyle.italic; restyle(line: false) { $0.with(italic: on) } }
        case .underline: let on = !shownStyle.underline; restyle(line: false) { $0.with(underline: on) }
        case .highlight:
            if mode == .markdown { wrap(in: "==") } else { let on = shownStyle.highlight == nil; restyle(line: false) { $0.highlighted(on ? TextStyle.marker : nil) } }
        case .link(let address): if selectedRange.length > 0 { edit(selectedRange) { $0.linked(address) } }
        case .code: wrap(in: "`")
        case .align(let alignment):
            self.alignment = alignment
            setTyping(typingStyle, kind: typingKind)
        case .paragraph(let kind): mode == .markdown ? setPrefix(kind) : setKind(kind)
        }
        settle()
        flow()
        onStyleChange?()
    }

    private func restyle(line: Bool, _ change: (TextStyle) -> TextStyle) {
        let range = selectedRange.length > 0 ? selectedRange : line ? caretParagraph : NSRange(location: 0, length: 0)
        if range.length > 0 { edit(range, change) }
        if selectedRange.length == 0 { setTyping(change(typingStyle), kind: shownKind) }
    }

    /// Changes the style of every run in `range`, as a step the box's own
    /// undo takes back.
    private func edit(_ range: NSRange, _ change: (TextStyle) -> TextStyle) {
        remember(range)
        textStorage.beginEditing()
        textStorage.enumerateAttribute(TextTypesetting.styleKey, in: range) { value, part, _ in
            let style = change(value as? TextStyle ?? typingStyle)
            let kind = textStorage.attribute(TextTypesetting.paragraphKey, at: part.location, effectiveRange: nil)
            textStorage.setAttributes(TextTypesetting.attributes(for: style, alignment: alignment, appearance: appearance), range: part)
            if let kind { textStorage.addAttribute(TextTypesetting.paragraphKey, value: kind, range: part) }
        }
        textStorage.endEditing()
    }

    /// The looks of `range` go on the box's undo stack. Only looks: the
    /// characters are the text view's own to undo.
    private func remember(_ range: NSRange) {
        let before = textStorage.attributedSubstring(from: range)
        undoManager?.registerUndo(withTarget: self) { box in
            MainActor.assumeIsolated {
                guard NSMaxRange(range) <= box.textStorage.length else { return }
                box.remember(range)
                before.enumerateAttributes(in: NSRange(location: 0, length: before.length)) { attributes, part, _ in
                    box.textStorage.setAttributes(attributes, range: NSRange(location: part.location + range.location, length: part.length))
                }
                box.settle()
                box.onStyleChange?()
            }
        }
    }

    /// Makes the caret's paragraph, or every one selected, `kind`, or body
    /// text again if it already is. A heading's size and weight go into its
    /// words, so they can be changed like any others.
    private func setKind(_ kind: TextParagraph) {
        let range = text16.paragraphRange(for: selectedRange), was = shownKind
        let next = kind == was ? .body : kind
        let sized: (TextStyle) -> TextStyle = { [bodyStyle] style in
            guard Self.isSized(next) || Self.isSized(was) else { return style }
            return style.with(size: Self.size(of: next, body: bodyStyle.size), bold: next == .title || next == .heading)
        }
        if range.length > 0 {
            edit(range, sized)
            if next == .body {
                textStorage.removeAttribute(TextTypesetting.paragraphKey, range: range)
            } else {
                textStorage.addAttribute(TextTypesetting.paragraphKey, value: next, range: range)
            }
        }
        setTyping(sized(typingStyle), kind: next)
    }

    private static func isSized(_ kind: TextParagraph) -> Bool { kind == .title || kind == .heading || kind == .small }

    static func size(of kind: TextParagraph, body: Double) -> Double {
        switch kind {
        case .title: (body * 1.7).rounded()
        case .heading: (body * 1.3).rounded()
        case .small: (body * 0.8).rounded()
        case .body, .bullet, .todo, .done, .quote: body
        }
    }

    // MARK: - Markdown's marks

    /// Puts `mark` round the words selected, or a pair of them at the caret.
    private func wrap(in mark: String) {
        guard mode == .markdown, let range = selectedTextRange else { return }
        let start = selectedRange.location, words = text16.substring(with: selectedRange)
        settling { replace(range, withText: mark + words + mark) }
        selectedRange = NSRange(location: start + mark.utf16.count, length: words.utf16.count)
    }

    /// Starts the caret's line with `kind`'s mark, in place of the one it
    /// has, or takes the mark away if it is that already. A heading steps
    /// from `#` to `##` to none.
    private func setPrefix(_ kind: TextParagraph) {
        let paragraph = caretParagraph, line = MarkdownText.parse(words(of: paragraph)), caret = selectedRange
        let next = switch kind {
        case .title, .heading: line.kind == .title ? "## " : line.kind == .heading ? "" : "# "
        case .bullet: line.kind == .bullet ? "" : "- "
        case .todo, .done: TextTypesetting.isTick(line.kind) ? "" : "- [ ] "
        case .quote: line.kind == .quote ? "" : "> "
        case .body, .small: ""
        }
        guard let range = textRange(NSRange(location: paragraph.location, length: line.prefix)) else { return }
        settling { replace(range, withText: next) }
        let moved = max(paragraph.location + next.utf16.count, caret.location + next.utf16.count - line.prefix)
        selectedRange = NSRange(location: min(moved, textStorage.length), length: caret.length)
    }

    private func textRange(_ range: NSRange) -> UITextRange? {
        guard let start = position(from: beginningOfDocument, offset: range.location), let end = position(from: start, offset: range.length) else { return nil }
        return textRange(from: start, to: end)
    }

    /// Whether the marks at `range` show: on the caret's line alone.
    private func showMarks(of paragraph: NSRange?) {
        guard mode == .markdown else { return }
        let old = openParagraph
        openParagraph = paragraph
        let all = NSRange(location: 0, length: textStorage.length)
        for range in [old, paragraph].compactMap({ $0 }).map({ NSIntersectionRange($0, all) }) where range.length > 0 {
            layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
    }

    // MARK: - Settling

    private func settling(_ body: () -> Void) {
        let was = isSettling
        isSettling = true
        body()
        isSettling = was
    }

    /// After any change: Markdown is read again, every paragraph is one kind
    /// with one line box, and the box is as large as its words.
    private func settle() {
        adoptStrays()
        if mode == .markdown {
            TextTypesetting.dress(textStorage, appearance: appearance)
            showMarks(of: isFirstResponder ? caretParagraph : nil)
        } else {
            for paragraph in TextTypesetting.paragraphRanges(of: text16) where paragraph.length > 0 {
                let kind = kind(at: paragraph)
                var set = NSRange(location: 0, length: 0)
                textStorage.attribute(TextTypesetting.paragraphKey, at: paragraph.location, longestEffectiveRange: &set, in: paragraph)
                guard set != paragraph else { continue }
                if kind == .body {
                    textStorage.removeAttribute(TextTypesetting.paragraphKey, range: paragraph)
                } else {
                    textStorage.addAttribute(TextTypesetting.paragraphKey, value: kind, range: paragraph)
                }
            }
        }
        TextTypesetting.restateParagraphs(in: textStorage, alignment: alignment, spacing: spacing, flush: openParagraph)
        fit()
    }

    private static let margin: CGFloat = 24

    /// The widest the words may be set before they wrap: to the page's edge,
    /// less a margin.
    private var widest: CGFloat {
        let page = CGFloat(geometry.width)
        return max(60, alignment == .leading ? page - frame.minX - Self.margin : page - 2 * Self.margin)
    }

    /// Words UIKit put in without a style, as it does with the first one
    /// typed on an empty line, a paste or a suggestion, take the caret's.
    private func adoptStrays() {
        var strays: [NSRange] = []
        textStorage.enumerateAttribute(TextTypesetting.styleKey, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            if value == nil { strays.append(range) }
        }
        for range in strays {
            textStorage.setAttributes(TextTypesetting.attributes(for: typingStyle, alignment: alignment, appearance: appearance), range: range)
            if mode != .markdown, typingKind != .body { textStorage.addAttribute(TextTypesetting.paragraphKey, value: typingKind, range: range) }
        }
    }

    /// The box is as wide as its words while no side has been dragged, and
    /// as tall as they are.
    private func fit() {
        if hugs {
            let middle = frame.midX, right = frame.maxX
            textContainer.widthTracksTextView = false
            textContainer.size = CGSize(width: widest, height: .greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: textContainer)
            var longest: CGFloat = 0, lines = 0
            layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, used, _, _, _ in
                lines += 1
                longest = max(longest, self.alignment == .leading ? used.maxX : used.width)
            }
            let wraps = lines > TextTypesetting.paragraphRanges(of: text16).count { $0.length > 0 }
            let width = wraps ? widest : min(widest, ceil(max(longest, TextTypesetting.indent(of: typingKind, size: typingStyle.size))) + 2)
            frame.size.width = width
            switch alignment {
            case .leading: break
            case .center: frame.origin.x = middle - width / 2
            case .trailing: frame.origin.x = right - width
            }
            textContainer.widthTracksTextView = true
            textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        }
        let height = ceil(sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height)
        frame.size.height = max(lineHeight, height)
        centre()
        if mode != .page, paperHeight == nil {
            // Words typed at the foot of the page push the ones before them
            // up, by whole rules, rather than run off it.
            let over = frame.maxY - (CGFloat(geometry.height) - Self.margin / 2), step = CGFloat(spacing ?? 1)
            if over > 0 { frame.origin.y -= min((over / step).rounded(.up) * step, (max(0, frame.minY) / step).rounded(.down) * step) }
        }
        marks.setNeedsDisplay()
        setNeedsLayout()
    }

    /// Words in a shape or on an arrow stay in the middle of it.
    private func centre() {
        guard let middle, let paperHeight else { return }
        let y = switch middle {
        case .shape(let form, let width): form.room(CGSize(width: width, height: paperHeight)).midY
        case .arrow: 0.0
        }
        frame.origin.y = y - frame.height / 2
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        marks.frame = bounds
        edges.frame = bounds
        leadingGrip.center = CGPoint(x: -TextGrip.gap * leadingGrip.transform.a, y: bounds.midY)
        trailingGrip.center = CGPoint(x: bounds.maxX + TextGrip.gap * trailingGrip.transform.a, y: bounds.midY)
    }

    /// The handles lie outside the bounds; without this a touch on one
    /// never reaches it.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if let paperHeight {
            // All of the note is its box: a tap below the words goes on with
            // them.
            let margin = CGFloat(StickyNote.margin)
            return CGRect(x: -margin, y: -frame.minY, width: bounds.width + 2 * margin, height: paperHeight).contains(point)
        }
        return bounds.contains(point) || [leadingGrip, trailingGrip].contains { !$0.isHidden && $0.frame.contains(point) }
    }

    /// Whether a touch at `point` is this box's: on its words or a handle.
    func takes(_ point: CGPoint) -> Bool { self.point(inside: point, with: nil) }

    /// The view the page has for it: the paper it lies on, for a note's.
    var outermost: UIView { superview is NotePaper ? superview! : self }

    func leave() { outermost.removeFromSuperview() }

    // MARK: - Sides

    /// `translation(in: superview)` is in page space, which is unzoomed
    /// because the scroll view zooms the content this view sits in. The
    /// hosted test pins that at a zoom other than 1.
    @objc private func handleSide(_ recognizer: UIPanGestureRecognizer) {
        let isLeading = recognizer === leadingRecognizer
        switch recognizer.state {
        case .began:
            beginSizing()
        case .changed:
            drag(isLeading ? .leading : .trailing, by: recognizer.translation(in: superview).x)
            recognizer.setTranslation(.zero, in: superview)
        case .ended, .cancelled, .failed:
            endSizing()
        case .possible, .recognized:
            break
        @unknown default:
            break
        }
    }

    enum Side { case leading, trailing }

    private var widthWanted: CGFloat = 0

    func beginSizing() {
        narrowest = longestWord()
        widthWanted = frame.width
        CanvasMotion.fade(over: Motion.fadeOut) { self.edges.alpha = 1 }
    }

    func endSizing() {
        CanvasMotion.fade(over: Motion.fadeOut) { self.edges.alpha = 0 }
        onCaretMove?()
    }

    /// The words wrap to the new width at the size they are, and the width
    /// stops at the longest of them, so none is ever cut.
    func drag(_ side: Side, by distance: CGFloat) {
        widthWanted += side == .trailing ? distance : -distance
        let room = side == .trailing ? CGFloat(geometry.width) - frame.minX : frame.maxX
        let width = min(max(narrowest, widthWanted), max(room - Self.margin / 2, narrowest))
        hugs = false
        if side == .leading { frame.origin.x = frame.maxX - width }
        frame.size.width = width
        fit()
    }

    private func longestWord() -> CGFloat {
        let shown = TextTypesetting.shown(committedLayer, appearance: appearance)
        let string = shown.string as NSString
        var widest: CGFloat = lineHeight
        for paragraph in TextTypesetting.paragraphRanges(of: string) where paragraph.length > 0 {
            let indent = (shown.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0
            var start = paragraph.location
            for i in paragraph.location ... NSMaxRange(paragraph) {
                let ends = i == NSMaxRange(paragraph) || CharacterSet.whitespacesAndNewlines.contains(Unicode.Scalar(string.character(at: i)) ?? " ")
                guard ends else { continue }
                if i > start { widest = max(widest, indent + ceil(shown.attributedSubstring(from: NSRange(location: start, length: i - start)).size().width) + 1) }
                start = i + 1
            }
        }
        return widest
    }

    // MARK: - Ticks

    /// Where a checklist's circles are, and the start of each one's paragraph.
    private var ticks: [(rect: CGRect, paragraph: NSRange)] {
        TextTypesetting.paragraphRanges(of: text16).compactMap { paragraph in
            guard paragraph.length > 0, paragraph != openParagraph, TextTypesetting.isTick(kind(at: paragraph)) else { return nil }
            let glyphs = visibleGlyphs(of: paragraph)
            guard glyphs.length > 0 else { return nil }
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let size = (textStorage.attribute(TextTypesetting.styleKey, at: paragraph.location, effectiveRange: nil) as? TextStyle)?.size ?? typingStyle.size
            return (CGRect(x: -8, y: line.minY, width: TextTypesetting.indent(of: .todo, size: size) + 8, height: line.height), paragraph)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === tickTap {
            let point = gestureRecognizer.location(in: self)
            return ticks.contains { $0.rect.contains(point) }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handleTick(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        guard let hit = ticks.first(where: { $0.rect.contains(point) }) else { return }
        toggleTick(of: hit.paragraph)
    }

    func toggleTick(of paragraph: NSRange) {
        if mode == .markdown {
            let isDone = MarkdownText.parse(words(of: paragraph)).kind == .done, caret = selectedRange
            guard let box = textRange(NSRange(location: paragraph.location + 3, length: 1)) else { return }
            settling { replace(box, withText: isDone ? " " : "x") }
            selectedRange = caret
        } else {
            remember(paragraph)
            textStorage.addAttribute(TextTypesetting.paragraphKey, value: kind(at: paragraph) == .done ? TextParagraph.todo : .done, range: paragraph)
        }
        settle()
        onStyleChange?()
    }

    // MARK: - UIScribbleInteractionDelegate

    /// The one place that says where Scribble may begin: inside the box.
    /// UIKit would otherwise let a stroke that starts a little outside the
    /// rect write into it, and outside the rect the Pencil is the canvas's.
    /// `location` is in this view's coordinates. The handles lie outside
    /// the bounds and are not writing surfaces.
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool {
        bounds.contains(location)
    }

    // MARK: - Typing

    /// The paragraph Return was pressed in, until the line end has landed.
    /// The line end goes in as any key does and the list is seen to after
    /// it: changed while the keyboard is still asking, the text and what
    /// autocorrection thinks it is come apart, and words are lost.
    private var returning: (kind: TextParagraph, line: String, start: Int, caret: Int)?

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text == "\n" { pressedReturn() }
        guard text == "\t", let onStep else { return true }
        onStep(1)
        return false
    }

    override var keyCommands: [UIKeyCommand]? {
        guard onStep != nil, markedTextRange == nil else { return super.keyCommands }
        let back = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(stepBack(_:)))
        back.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [back]
    }

    @objc private func stepBack(_ sender: Any?) { onStep?(-1) }

    override func insertText(_ text: String) {
        if text == "\n" { pressedReturn() }
        super.insertText(text)
    }

    private func pressedReturn() {
        guard !isSettling, markedTextRange == nil else { return }
        let paragraph = caretParagraph
        returning = (shownKind, words(of: paragraph), paragraph.location, selectedRange.location)
    }

    /// Return goes on with a list, ends one on an empty item, and leaves a
    /// heading for body text.
    private func finishReturn(kind: TextParagraph, line: String, start: Int, caret: Int) {
        let after = selectedRange.location
        guard after > 0, text16.character(at: after - 1) == 0x0A else { return }
        if mode == .markdown {
            let prefix = MarkdownText.parse(line).prefix
            if prefix > 0, prefix == line.utf16.count {
                // An empty item and the line end after it.
                if let item = textRange(NSRange(location: start, length: after - start)) { settling { replace(item, withText: "") } }
            } else if caret >= start + prefix, let here = selectedTextRange {
                let goesOn = MarkdownText.continuation(of: line)
                if !goesOn.isEmpty { settling { replace(here, withText: goesOn) } }
            }
            return
        }
        guard kind != .body else { return }
        let isItem = kind == .bullet || kind == .quote || TextTypesetting.isTick(kind)
        if isItem, line.isEmpty {
            if let end = textRange(NSRange(location: after - 1, length: 1)) { settling { replace(end, withText: "") } }
            let paragraph = caretParagraph
            if paragraph.length > 0 { textStorage.removeAttribute(TextTypesetting.paragraphKey, range: paragraph) }
            setTyping(typingStyle, kind: .body)
            return
        }
        let rest = caretParagraph, leavesHeading = Self.isSized(kind) && words(of: rest).isEmpty
        let next: TextParagraph = leavesHeading ? .body : kind == .done ? .todo : kind
        if rest.length > 0 {
            textStorage.removeAttribute(TextTypesetting.paragraphKey, range: rest)
            if next != .body { textStorage.addAttribute(TextTypesetting.paragraphKey, value: next, range: rest) }
        }
        setTyping(leavesHeading ? typingStyle.with(size: bodyStyle.size, bold: false) : typingStyle, kind: next)
    }

    /// Delete at the start of a list item or a heading makes it body text
    /// before it joins the paragraph above.
    override func deleteBackward() {
        if mode != .markdown, selectedRange.length == 0, markedTextRange == nil, selectedRange.location == caretParagraph.location, shownKind != .body {
            setKind(shownKind)
            changed()
            return
        }
        super.deleteBackward()
    }

    /// What starts a list or a heading as it is typed, in text that isn't
    /// Markdown: the mark goes and the paragraph becomes what it says.
    private static let shortcuts: [(mark: String, kind: TextParagraph)] = [
        ("# ", .title), ("## ", .heading), ("- ", .bullet), ("* ", .bullet), ("[] ", .todo), ("[ ] ", .todo), ("> ", .quote),
    ]

    private func takeShortcut() {
        guard mode != .markdown, markedTextRange == nil, selectedRange.length == 0 else { return }
        takeBold()
        guard shownKind == .body else { return }
        let paragraph = caretParagraph, line = words(of: paragraph)
        if let found = Self.shortcuts.first(where: { line.hasPrefix($0.mark) }), selectedRange.location - paragraph.location >= found.mark.utf16.count,
           let mark = textRange(NSRange(location: paragraph.location, length: found.mark.utf16.count)) {
            settling { replace(mark, withText: "") }
            setKind(found.kind)
        }
    }

    /// `**words**`, closed at the caret, are bold.
    private func takeBold() {
        let paragraph = caretParagraph
        let before = text16.substring(with: NSRange(location: paragraph.location, length: selectedRange.location - paragraph.location))
        guard before.hasSuffix("**"), let span = MarkdownText.parse(before).spans.last(where: { $0.trait == .bold }),
              NSMaxRange(span.range) + 2 == before.utf16.count else { return }
        let words = NSRange(location: paragraph.location + span.range.location, length: span.range.length)
        guard let close = textRange(NSRange(location: NSMaxRange(words), length: 2)) else { return }
        settling { replace(close, withText: "") }
        guard let open = textRange(NSRange(location: words.location - 2, length: 2)) else { return }
        settling { replace(open, withText: "") }
        edit(NSRange(location: words.location - 2, length: words.length)) { $0.with(bold: true) }
        selectedRange = NSRange(location: NSMaxRange(words) - 2, length: 0)
        setTyping(typingStyle.with(bold: false), kind: shownKind)
    }

    // MARK: - UITextViewDelegate

    /// The box grows with its text: a synchronous layout query inside
    /// UIKit's own callback, which the Structure rule allows.
    func textViewDidChange(_ textView: UITextView) {
        guard !isSettling else { return }
        guard markedTextRange == nil else {
            // A word still being composed is the keyboard's, attributes and
            // all; it is read once it lands.
            fit()
            onCaretMove?()
            return
        }
        if let pressed = returning {
            returning = nil
            finishReturn(kind: pressed.kind, line: pressed.line, start: pressed.start, caret: pressed.caret)
        } else {
            takeShortcut()
        }
        changed()
    }

    private func changed() {
        settle()
        flow()
        // UIKit reports the caret again after the change; the paragraph it
        // is in keeps what it was just made.
        lastEmpty = caretParagraph.length == 0 ? caretParagraph.location : nil
        for grip in [leadingGrip, trailingGrip] { grip.isHidden = mode == .page || textStorage.length == 0 || paperHeight != nil }
        onCaretMove?()
        onStyleChange?()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isSettling, returning == nil else { return }
        // What is typed goes on as the words before the caret are, not as
        // UIKit reads them: a Markdown heading is typed in the size it is
        // kept at, not the one it is shown at.
        let caret = selectedRange.location, paragraph = caretParagraph
        if paragraph.length > 0 {
            let from = caret > paragraph.location ? caret - 1 : min(caret, textStorage.length - 1)
            let style = textStorage.attribute(TextTypesetting.styleKey, at: from, effectiveRange: nil) as? TextStyle ?? typingStyle
            // A link ends where it ends: only what is typed inside one is it.
            let after = caret < textStorage.length ? textStorage.attribute(TextTypesetting.styleKey, at: caret, effectiveRange: nil) as? TextStyle : nil
            if markedTextRange == nil { setTyping(from < caret && after?.link == style.link ? style : style.unlinked, kind: kind(at: paragraph)) }
        } else if typingKind != .body, paragraph.location > 0, paragraph.location != lastEmpty {
            setTyping(typingStyle, kind: .body)
        }
        lastEmpty = paragraph.length == 0 ? paragraph.location : nil
        if mode == .markdown, isFirstResponder, paragraph != openParagraph {
            showMarks(of: paragraph)
            TextTypesetting.restateParagraphs(in: textStorage, alignment: alignment, spacing: spacing, flush: paragraph)
            fit()
        }
        onCaretMove?()
        onStyleChange?()
    }

    /// The empty paragraph the caret was last in, whose kind only the caret
    /// knows.
    private var lastEmpty: Int?

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let did = super.becomeFirstResponder()
        if did, mode == .markdown { settle() }
        return did
    }

    // MARK: - Page text

    /// Every paragraph as it was last laid out, to tell what moved.
    private var laid: [(words: String, height: CGFloat)] = []

    private func heights() -> [(words: String, height: CGFloat)] {
        guard mode == .page else { return [] }
        return TextTypesetting.paragraphRanges(of: text16).map { paragraph in
            guard paragraph.length > 0 else { return ("", lineHeight) }
            let glyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            var height: CGFloat = 0
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, _, _ in height += line.height }
            return (words(of: paragraph), height)
        }
    }

    /// What is below the paragraphs that changed moves as they did, and what
    /// no longer fits the column goes to the next page.
    private func flow() {
        if let paperHeight {
            // A note or a shape is made taller for words it has no room for.
            let over = switch middle {
            case nil: frame.maxY + paperFoot - paperHeight
            case .shape(let form, let width): CGFloat(form.height(holding: frame.height, width: width, least: paperHeight)) - paperHeight
            case .arrow: CGFloat.zero
            }
            if over > 0.5, onMakeRoom?(frame.maxY, over) != nil {
                self.paperHeight = paperHeight + over
                (superview as? NotePaper)?.bounds.size.height = paperHeight + over
                centre()
            }
            return
        }
        guard mode == .page, !isSettling else { return }
        let was = laid, now = heights()
        laid = now
        var same = 0
        while same < min(was.count, now.count), was[was.count - 1 - same] == now[now.count - 1 - same] { same += 1 }
        let old = was.dropLast(same).reduce(0) { $0 + $1.height }, new = now.dropLast(same).reduce(0) { $0 + $1.height }
        if old != new, let lowest = onMakeRoom?(frame.minY + old, new - old) { foot = lowest }
        runOver()
    }

    private func runOver() {
        let foot = foot - frame.minY + 0.5
        guard frame.height > foot else { return }
        var cut = textStorage.length
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { line, _, _, glyphs, stop in
            guard line.maxY > foot else { return }
            cut = self.layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location
            stop.pointee = true
        }
        guard cut > 0 else { return }
        var rest = committedLayer.passage.split(at: cut).after
        let caret = selectedRange.location
        // Blank lines at the break are the break: the next page starts with
        // the words after them, or with the caret.
        let blank = min(rest.string.utf16.prefix { $0 == 0x0A }.count, caret >= cut ? caret - cut : .max)
        if blank > 0 { rest = rest.split(at: blank).after }
        // Asked for while this box is still the one typed in: a box that
        // isn't answers with the canvas's.
        let undo = undoManager
        guard onRunOver?(rest, caret >= cut ? caret - cut - blank : nil) == true else { return }
        let atStart = text16.character(at: cut - 1) == 0x0A
        // The box's own undo would put words back at places that are gone.
        undo?.removeAllActions()
        settling {
            textStorage.deleteCharacters(in: NSRange(location: atStart ? cut - 1 : cut, length: textStorage.length - cut + (atStart ? 1 : 0)))
            selectedRange = NSRange(location: min(caret, textStorage.length), length: 0)
        }
        settle()
        laid = heights()
        if caret >= cut { onLeave?() }
    }

    /// The caret goes where the tap was. Below the end of the page's own
    /// text, with a drawing between, it goes to the line that was tapped, so
    /// the words come after the drawing; `things` are what is on the page.
    func putCaret(at point: CGPoint, clearOf things: [CGRect]) {
        if point.y > bounds.maxY, mode == .page {
            let between = things.contains { thing in
                let box = thing.offsetBy(dx: -frame.minX, dy: -frame.minY)
                return box.maxY > bounds.maxY && box.minY < point.y && box.maxX > 0 && box.minX < bounds.maxX
            }
            if between {
                let end = textStorage.length == 0 ? 0 : bounds.maxY
                let lines = Int(((min(point.y, CGFloat(geometry.textFoot) - frame.minY - lineHeight) - end) / lineHeight).rounded(.down)) + (textStorage.length == 0 ? 0 : 1)
                if lines > 0 {
                    setTyping(plainStyle, kind: .body)
                    settling {
                        textStorage.append(NSAttributedString(string: String(repeating: "\n", count: lines), attributes: typingAttributes))
                    }
                    settle()
                    laid = heights()
                }
            }
            selectedRange = NSRange(location: textStorage.length, length: 0)
            return
        }
        if let place = closestPosition(to: point) { selectedTextRange = textRange(from: place, to: place) }
    }

    // MARK: - Marks

    /// Highlights, list marks and quote bars, from this box's own layout, as
    /// the renderer draws them from its.
    fileprivate func drawMarks(in context: CGContext) {
        let manager = layoutManager
        textStorage.enumerateAttribute(TextTypesetting.highlightKey, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let value, let font = textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont else { return }
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            manager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, container, lineGlyphs, _ in
                let part = NSIntersectionRange(lineGlyphs, glyphs)
                guard part.length > 0 else { return }
                let box = manager.boundingRect(forGlyphRange: part, in: container), baseline = self.baseline(ofLineAt: part.location)
                context.setFillColor(TextTypesetting.highlight(value, appearance: self.appearance))
                context.fill(CGRect(x: box.minX, y: baseline - font.ascender, width: box.width, height: font.ascender - font.descender))
            }
        }
        for paragraph in TextTypesetting.paragraphRanges(of: text16) where paragraph != openParagraph || mode != .markdown {
            let kind = kind(at: paragraph)
            guard kind != .body else { continue }
            guard paragraph.length > 0 else {
                let line = manager.extraLineFragmentRect
                let height = line.height > 0 ? line : CGRect(x: 0, y: 0, width: 0, height: lineHeight)
                TextTypesetting.drawMark(
                    kind, style: typingStyle, baseline: height.minY + lineHeight - CGFloat(TextTypesetting.descent(of: typingStyle)),
                    line: height.minY ... height.minY + lineHeight, isFirst: true, appearance: appearance, in: context
                )
                continue
            }
            guard let style = textStorage.attribute(TextTypesetting.styleKey, at: paragraph.location, effectiveRange: nil) as? TextStyle else { continue }
            let glyphs = visibleGlyphs(of: paragraph)
            manager.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
                let isFirst = NSLocationInRange(glyphs.location, lineGlyphs)
                TextTypesetting.drawMark(
                    kind, style: style, baseline: self.baseline(ofLineAt: isFirst ? glyphs.location : lineGlyphs.location), line: line.minY ... line.maxY,
                    isFirst: isFirst, appearance: self.appearance, in: context
                )
            }
        }
    }

    /// A paragraph's glyphs from its first word on. A Markdown mark that is
    /// hidden has no place of its own: TextKit can leave it on the line above.
    private func visibleGlyphs(of paragraph: NSRange) -> NSRange {
        var start = paragraph.location
        while start < NSMaxRange(paragraph) - 1, paragraph != openParagraph,
              textStorage.attribute(TextTypesetting.markKey, at: start, effectiveRange: nil) != nil { start += 1 }
        return layoutManager.glyphRange(forCharacterRange: NSRange(location: start, length: NSMaxRange(paragraph) - start), actualCharacterRange: nil)
    }

    private func baseline(ofLineAt glyph: Int) -> CGFloat {
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return line.minY + layoutManager.location(forGlyphAt: glyph).y
    }
}

/// Leaves Markdown's marks without a glyph everywhere but on the caret's
/// line, so the words are set where the renderer, which never sees the
/// marks, sets them. Apart from the box because TextKit asks from outside
/// the main actor's rules; it only ever asks on the main thread, in layout.
private final class MarkHider: NSObject, NSLayoutManagerDelegate {
    /// The paragraph whose marks show.
    var open: NSRange?

    func layoutManager(
        _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
        font: UIFont, forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = layoutManager.textStorage else { return 0 }
        var shown = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length)), hides = false
        for i in 0 ..< glyphRange.length {
            let character = characterIndexes[i]
            if let open, NSLocationInRange(character, open) { continue }
            guard storage.attribute(TextTypesetting.markKey, at: character, effectiveRange: nil) != nil else { continue }
            shown[i] = .null
            hides = true
        }
        guard hides else { return 0 }
        layoutManager.setGlyphs(glyphs, properties: shown, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        return glyphRange.length
    }
}

/// What the bar can do to an open box.
enum TextAction: Equatable {
    case paragraph(TextParagraph)
    case font(TextFont), color(RGBA8)
    /// Larger or smaller by this many points.
    case step(Double)
    case bold, italic, underline, highlight
    /// The address the words selected open, or nil for none.
    case link(String?)
    /// Markdown's own.
    case code
    case align(TextAlignment)

    static let sizes: ClosedRange<Double> = 8...144

    /// Whether the next text should begin with it too.
    var isStyle: Bool {
        switch self {
        case .font, .color, .step, .align: true
        case .paragraph, .bold, .italic, .underline, .highlight, .link, .code: false
        }
    }
}

/// Drawn beneath the words, in the box's own coordinates.
private final class TextMarksView: UIView {
    weak var owner: TextEditingView?

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        owner?.drawMarks(in: context)
    }
}

/// A handle on one side of an open box: a short bar in a fingertip's room.
final class TextGrip: UIView {
    static let gap: CGFloat = 14
    private let bar = UIView()

    var color: UIColor? {
        get { bar.backgroundColor }
        set { bar.backgroundColor = newValue }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        bar.frame = CGRect(x: 19.5, y: 9, width: 5, height: 26)
        bar.layer.cornerRadius = 2.5
        bar.isUserInteractionEnabled = false
        addSubview(bar)
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TextGrip is created in code only") }
}

/// A sticky note's paper under the box that types on it: nothing to see, and
/// the note's own points for the box to be framed in, turned and sized as the
/// note is.
final class NotePaper: UIView {
    /// How much larger the note is on the page than its own points.
    let scale: CGFloat
    let toPage: CGAffineTransform

    init(holding box: TextEditingView, size: CGSize, toPage: CGAffineTransform) {
        self.toPage = toPage
        scale = hypot(toPage.a, toPage.b)
        super.init(frame: CGRect(origin: .zero, size: size))
        layer.anchorPoint = .zero
        layer.position = CGPoint(x: toPage.tx, y: toPage.ty)
        layer.setAffineTransform(CGAffineTransform(a: toPage.a, b: toPage.b, c: toPage.c, d: toPage.d, tx: 0, ty: 0))
        addSubview(box)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("NotePaper is created in code only") }

    /// The box says where it is touched, below the words too. The size is for
    /// VoiceOver, which finds nothing in a view with none.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        subviews.contains { $0.point(inside: convert(point, to: $0), with: event) }
    }
}
