import Foundation

/// A document's XML, changed where the system's converter would lose something
/// of it (iPadOS 27.0), and what it says that the page made of it has to be
/// told.
///
/// The converter makes one long page of a document, without a break in it, and
/// leaves out where Word's pages ended, the space Word's own defaults put
/// between paragraphs, a table's style, footnotes and formulas. What it can be
/// made to say by writing the XML differently is written so. The rest goes
/// beside the page (`WordFacts`), and a mark in the words says what of it is
/// meant where: `open`, a letter, a number, `close`.
///
/// - `p`: this is the paragraph of that number.
/// - `b`, `l`, `k`: a page ends here, as the document says or as Word had it
///   when it saved the file, or a column does.
/// - `t`: the table of that number begins.
/// - `o`, `z`: what is between them is the object of that number.
/// - `m`: here is the formula of that number.
/// - `n`: here the footnote of that number is meant.
/// - `i`, `j`: the number of this page, and how many there are.
/// - `w`: the tab after this has a line under it.
/// - `u`, `v`, `x`: what is before the second of them is said as what is
///   between it and the third, which stands small above it.
/// - `e`: the endnotes begin.
/// - `h`: what follows is the part of that number, up to the next.
struct WordMarkup {
    private(set) var facts = WordFacts()
    private(set) var formulas: [WordDocument.Formula] = []
    /// The parts that are written again, by their names.
    private(set) var changes: [String: Data] = [:]

    private let file: OfficeParts
    private var styles: WordStyles
    /// What the document refers to, with what its headers, footers and notes
    /// do: they are written into it.
    private var relations: OfficeNode?
    /// Those already in it, written at the end of the document.
    private var parts: [OfficeNode] = []
    /// Which a header, a footer or a note is, by its own name.
    private var partNumbers: [String: Int] = [:]
    /// How many footnotes and endnotes have been met.
    private var footnoteCount = 0, endnotes: [OfficeNode] = []
    private var notes: [String: [String: OfficeNode]] = [:]

    private static let damaged = OfficeFault(.damaged, .word)

    init(_ file: OfficeParts) throws(OfficeFault) {
        self.file = file
        guard let document = OfficeNode.read(try file.read(file.main)) else { throw Self.damaged }
        // PowerPoint's and Excel's files are zips of XML too.
        guard document.name.split(separator: ":").last == "document" else { throw OfficeFault(.notOne, .word) }
        let known = file.has(OfficeParts.relationsPart(of: file.main)) ? try file.relations(of: file.main) : [:]
        func part(_ kind: String) throws(OfficeFault) -> (name: String, root: OfficeNode)? {
            guard let name = known.values.first(where: { $0.kind == kind })?.target, file.has(name) else { return nil }
            guard let root = OfficeNode.read(try file.read(name)) else { throw Self.damaged }
            return (name, root)
        }
        let own = try part("styles"), settings = try part("settings")?.root
        styles = WordStyles(own?.root ?? OfficeNode("w:styles"))
        guard let body = document["w:body"] else {
            // Written with other prefixes, which nothing does. It comes in as
            // the system has it.
            if document.name == "w:document" { throw Self.damaged }
            return
        }
        guard Self.hasAnything(body) else { throw OfficeFault(.empty, .word) }
        facts.hasEvenPages = settings?["w:evenAndOddHeaders"]?.isOn ?? false
        facts.tab = settings?["w:defaultTabStop"]?.points("w:val") ?? 36
        let mode = settings?["w:compat"]?.all("w:compatSetting").first { $0.attributes["w:name"] == "compatibilityMode" }
        facts.isTableAtMargin = mode?.number("w:val") ?? 12 >= 15
        facts.pageCount = try Self.pageCount(of: file)

        let links = OfficeParts.relationsPart(of: file.main)
        relations = file.has(links) ? OfficeNode.read(try file.read(links)) : nil
        for kind in ["footnote", "endnote"] {
            guard let (name, root) = try part("\(kind)s") else { continue }
            try adopt(root, from: name)
            notes[kind] = Dictionary(root.all("w:\(kind)").compactMap { note in note.attributes["w:id"].map { ($0, note) } }, uniquingKeysWith: { $1 })
        }
        try readSections(of: body, known)
        body.children = mend(body.children, in: .init())
        let end = body.children.lastIndex { $0.name == "w:sectPr" } ?? body.children.endIndex
        var last: [OfficeNode] = []
        if !endnotes.isEmpty { last += [OfficeNode("w:p", [:], [Self.mark("e")])] + endnotes }
        for (number, part) in parts.enumerated() { last += [OfficeNode("w:p", [:], [Self.mark("h\(number)")])] + part.children }
        body.children.insert(contentsOf: last, at: end)

        changes[file.main] = document.xml
        if let relations { changes[links] = relations.xml }
        if let own {
            own.root.visit { $0.name == "w:pPr" ? Self.plainSpacing($0) : () }
            styles.bakeDefaults()
            changes[own.name] = own.root.xml
        }
    }

    /// Whether there is a word, a picture or a formula in it.
    private static func hasAnything(_ body: OfficeNode) -> Bool {
        body.contains { ["w:drawing", "w:pict", "w:object", "m:oMath", "w:sym"].contains($0.name) || $0.name == "w:t" && $0.text.contains { !$0.isWhitespace } }
    }

    private static func pageCount(of file: OfficeParts) throws(OfficeFault) -> Int? {
        guard let name = try file.relations(of: "").values.first(where: { $0.kind == "extended-properties" })?.target, file.has(name),
              let count = OfficeNode.read(try file.read(name))?["Pages"].flatMap({ Int($0.text) }), count > 0 else { return nil }
        return count
    }

    // MARK: Marks

    static func mark(_ text: String) -> OfficeNode {
        OfficeNode("w:r", [:], [written(text)])
    }

    private static func written(_ text: String) -> OfficeNode {
        OfficeNode("w:t", [:], [OfficeNode(words: "\(SlideMarkup.open)\(text)\(SlideMarkup.close)")])
    }

    private static func words(_ text: String) -> OfficeNode {
        OfficeNode("w:t", ["xml:space": "preserve"], [OfficeNode(words: text)])
    }

    // MARK: Parts written into the document

    /// Has the document refer to all that `part`, called `name`, does.
    private mutating func adopt(_ part: OfficeNode, from name: String) throws(OfficeFault) {
        let own = OfficeParts.relationsPart(of: name), prefix = "tn\(relations?.children.count ?? 0)x"
        guard relations != nil, file.has(own), let links = OfficeNode.read(try file.read(own)), !links.children.isEmpty else { return }
        let folder = OfficeParts.folder(of: name)
        for link in links.children where !link.name.isEmpty {
            guard let id = link.attributes["Id"], let target = link.attributes["Target"] else { continue }
            link.attributes["Id"] = prefix + id
            if link.attributes["TargetMode"] != "External" { link.attributes["Target"] = "/" + OfficeParts.place(target[...], from: folder) }
            relations?.children.append(link)
        }
        part.visit { node in
            for (name, value) in node.attributes where name.hasPrefix("r:") { node.attributes[name] = prefix + value }
        }
    }

    private mutating func addPart(_ children: [OfficeNode]) -> Int {
        parts.append(OfficeNode("part", [:], children))
        return parts.count - 1
    }

    // MARK: Sections

    private mutating func readSections(of body: OfficeNode, _ known: [String: OfficeParts.Relation]) throws(OfficeFault) {
        var all: [OfficeNode] = []
        body.visit { if $0.name == "w:sectPr" { all.append($0) } }
        for said in all {
            var section = WordFacts.Section(), before = facts.sections.last
            if let size = said["w:pgSz"] {
                section.width = size.points("w:w") ?? section.width
                section.height = size.points("w:h") ?? section.height
            }
            if let margins = said["w:pgMar"] {
                // A negative one holds even against a taller header.
                section.top = abs(margins.points("w:top") ?? section.top)
                section.bottom = abs(margins.points("w:bottom") ?? section.bottom)
                section.left = (margins.points("w:left") ?? section.left) + (margins.points("w:gutter") ?? 0)
                section.right = margins.points("w:right") ?? section.right
                section.header = margins.points("w:header") ?? section.header
                section.footer = margins.points("w:footer") ?? section.footer
            }
            // Word leaves no less than this for the words.
            if section.width - section.left - section.right < 36 { (section.left, section.right) = (0, 0) }
            if section.height - section.top - section.bottom < 36 { (section.top, section.bottom) = (0, 0) }
            let room = section.width - section.left - section.right, columns = said["w:cols"]
            let count = min(max(Int(columns?.number("w:num") ?? 1), 1), 12), each = columns?.all("w:col") ?? []
            if count > 1, columns?.attributes["w:equalWidth"].map({ ["0", "false", "off"].contains($0) }) == true, each.count == count {
                section.columns = each.map { [max($0.points("w:w") ?? room / Double(count), 12), $0.points("w:space") ?? 0] }
            } else if count > 1 {
                let space = min(max(columns?.points("w:space") ?? 36, 0), room / Double(count)), width = (room - space * Double(count - 1)) / Double(count)
                section.columns = (0..<count).map { [width, $0 == count - 1 ? 0 : space] }
            }
            let kind = said["w:type"]?.value
            section.isContinuous = kind == "continuous" && !facts.sections.isEmpty
            section.side = kind == "oddPage" ? 1 : kind == "evenPage" ? 2 : 0
            section.start = said["w:pgNumType"]?.number("w:start").map { Int($0) }
            section.numbers = said["w:pgNumType"]?.attributes["w:fmt"] ?? "decimal"
            section.hasFirst = said["w:titlePg"]?.isOn ?? false
            // What a section leaves out is as in the one before.
            section.heads = before?.heads ?? [:]
            section.feet = before?.feet ?? [:]
            for (name, way) in [("w:headerReference", \WordFacts.Section.heads), ("w:footerReference", \.feet)] {
                for reference in said.all(name) {
                    guard let which = reference.attributes["w:type"], let target = known[reference.attributes["r:id"] ?? ""]?.target, file.has(target) else { continue }
                    if partNumbers[target] == nil {
                        guard let root = OfficeNode.read(try file.read(target)) else { throw Self.damaged }
                        try adopt(root, from: target)
                        partNumbers[target] = addPart(mend(root.children, in: .init(isRunning: true)))
                    }
                    section[keyPath: way][which] = partNumbers[target]
                }
            }
            said.children.removeAll { $0.name == "w:headerReference" || $0.name == "w:footerReference" }
            before = section
            facts.sections.append(section)
        }
        if facts.sections.isEmpty { facts.sections = [.init()] }
    }

    // MARK: What stands one under another

    /// Where some of the document is.
    private struct Place {
        /// In a header, a footer or a note, where no page ends and nothing has
        /// a note.
        var isRunning = false
        /// In a text box, where no page can end.
        var isInside = false
        /// What the style of the table round it says of its cell, the nearest
        /// first.
        var cell: [OfficeNode] = []
        /// What that says of the words of this paragraph.
        var looks: [OfficeNode] = []
    }

    private mutating func mend(_ nodes: [OfficeNode], in place: Place) -> [OfficeNode] {
        nodes.flatMap { mend($0, in: place) }
    }

    private mutating func mend(_ node: OfficeNode, in place: Place) -> [OfficeNode] {
        switch node.name {
        case "w:p":
            mendParagraph(node, in: place)
        case "w:tbl":
            mendTable(node, in: place)
        case "mc:AlternateContent":
            return mend(Self.chosen(node).node.children, in: place)
        // What moved is in the document as what was put in is.
        case "w:moveTo":
            node.name = "w:ins"
            node.children = mend(node.children, in: place)
        case "w:moveFrom", "w:del": return []
        case "w:sectPr", "": break
        default: node.children = mend(node.children, in: place)
        }
        return [node]
    }

    /// Which of the ways a thing is written in to take. The converter knows
    /// shapes; what else is written in a new way, as what is drawn with a
    /// pencil is, it leaves out, where the old way has a picture.
    private static func chosen(_ node: OfficeNode) -> (node: OfficeNode, isNew: Bool) {
        let known: Set<Substring> = ["wps", "wpg", "wp14", "w14", "w15"]
        for choice in node.all("mc:Choice") where (choice.attributes["Requires"] ?? "").split(separator: " ").allSatisfy(known.contains) { return (choice, true) }
        return (node["mc:Fallback"] ?? OfficeNode("mc:Fallback"), false)
    }

    // MARK: A paragraph

    private mutating func mendParagraph(_ node: OfficeNode, in place: Place) {
        var said = WordFacts.Paragraph()
        said.style = styles.number(of: node)
        if styles.isOn("w:contextualSpacing", node) { said.isClose = true }
        if styles.isOn("w:bidi", node) { said.isRightToLeft = true }
        if styles.isOn("w:pageBreakBefore", node), !place.isInside, !place.isRunning { said.startsPage = true }
        if styles.isOn("w:keepNext", node) { said.staysWithNext = true }
        if styles.isOn("w:keepLines", node) { said.staysWhole = true }
        if let control = styles.says("w:widowControl", node), !control.isOn { said.isLoose = true }
        func isWeb(_ way: String) -> Bool { ["1", "true", "on"].contains(styles.says("w:spacing", way, node)) }
        if isWeb("w:beforeAutospacing") { said.isAutoBefore = true }
        if isWeb("w:afterAutospacing") { said.isAutoAfter = true }
        let tabs = styles.tabs(node).compactMap { tab -> WordFacts.Tab? in
            guard let at = tab.points("w:pos"), let kind = tab.value, kind != "bar", kind != "num" else { return nil }
            let leader = tab.attributes["w:leader"].flatMap { $0 == "none" ? nil : $0 }
            return .init(at: at, kind: ["start": "left", "end": "right"][kind] ?? kind, leader: leader)
        }
        if !tabs.isEmpty { said.tabs = tabs.sorted { $0.at < $1.at } }
        said.shade = Self.shade(styles.says("w:shd", node))
        if let border = styles.says("w:pBdr", node) {
            let edges = Dictionary(border.children.compactMap { edge in Self.edge(edge).map { (String(edge.name.dropFirst(2)), $0) } }, uniquingKeysWith: { $1 })
            if !edges.isEmpty { said.edges = edges }
        }
        for way in ["w:pBdr", "w:shd"] { node["w:pPr"]?.children.removeAll { $0.name == way } }
        if node["w:pPr"]?["w:sectPr"] != nil {
            said.ends = facts.paragraphs.count { $0.ends != nil }
        }
        if let own = node["w:pPr"] {
            Self.plainSpacing(own)
        }
        fillFromTable(node, place)
        if node.children.contains(where: { $0.name == "m:oMathPara" }), styles.says("w:jc", node) == nil {
            node.making("w:pPr").children.append(OfficeNode("w:jc", ["w:val": "center"]))
        }
        let number = facts.paragraphs.count
        facts.paragraphs.append(said)
        Self.foldNumbers(in: node)
        var inside = place
        inside.looks = looks(of: node, place)
        node.children = mendRuns(node.children, in: inside)
        // An empty one is as high as the words that would be written in it.
        let mark = Self.mark("p\(number)")
        if let look = node["w:pPr"]?["w:rPr"] { mark.children.insert(look.copy, at: 0) }
        Self.insert(mark, in: node)
    }

    /// The space between lines as the converter reads it. It takes a height as
    /// so many lines, so one is written as more lines than anyone asks for,
    /// 10,000 past what it is at least and 20,000 past what it is exactly.
    private static func plainSpacing(_ properties: OfficeNode) {
        guard let spacing = properties["w:spacing"] else { return }
        if let rule = spacing.attributes["w:lineRule"], rule != "auto", let line = spacing.number("w:line") {
            spacing.attributes["w:line"] = String(Int((rule == "exact" ? 20_000 : 10_000) + min(max(line, 0), 9_999)))
            spacing.attributes["w:lineRule"] = "auto"
        }
        // What a web page puts between paragraphs is 14 points here.
        for way in ["w:before", "w:after"] where ["1", "true", "on"].contains(spacing.attributes["\(way)Autospacing"]) {
            spacing.attributes[way] = "280"
            spacing.attributes["\(way)Autospacing"] = nil
        }
    }

    private static func shade(_ node: OfficeNode?) -> String? {
        guard let node, node.value != "nil", let fill = color(node.attributes["w:fill"]) else { return nil }
        return fill
    }

    private static func color(_ said: String?) -> String? {
        guard let said, said.count == 6, said.allSatisfy(\.isHexDigit) else { return nil }
        return "#\(said)"
    }

    private static func edge(_ node: OfficeNode) -> WordFacts.Edge? {
        guard let kind = node.value, kind != "nil", kind != "none" else { return nil }
        let style = switch kind {
        case "dotted": "dotted"
        case "dashed", "dashSmallGap", "dotDash", "dotDotDash": "dashed"
        case "double", "triple": "double"
        default: "solid"
        }
        return .init(width: max((node.number("w:sz") ?? 4) / 8, style == "double" ? 1.5 : 0.25), color: color(node.attributes["w:color"]) ?? "#000000", style: style, gap: node.number("w:space") ?? 0)
    }

    // MARK: Runs

    private mutating func mendRuns(_ nodes: [OfficeNode], in place: Place) -> [OfficeNode] {
        nodes.flatMap { node -> [OfficeNode] in
            switch node.name {
            case "w:r": return mendRun(node, in: place)
            case "m:oMathPara", "m:oMath":
                return (node.name == "m:oMath" ? [node] : node.all("m:oMath")).map { formula in
                    formulas.append(.init(latex: WordFormula.latex(formula), words: formula.text, isInline: node.name == "m:oMath"))
                    return Self.mark("m\(formulas.count - 1)")
                }
            case "w:moveFrom", "w:del", "w:proofErr", "w:commentRangeStart", "w:commentRangeEnd": return []
            case "w:moveTo":
                node.name = "w:ins"
                node.children = mendRuns(node.children, in: place)
                return [node]
            case "mc:AlternateContent": return mendRuns(Self.chosen(node).node.children, in: place)
            case "w:pPr", "": return [node]
            default:
                node.children = mendRuns(node.children, in: place)
                return [node]
            }
        }
    }

    private mutating func mendRun(_ node: OfficeNode, in place: Place) -> [OfficeNode] {
        // How a word is said is runs in a run.
        if let ruby = node["w:ruby"] {
            let base = mendRuns(ruby["w:rubyBase"]?.children ?? [], in: place), above = mendRuns(ruby["w:rt"]?.children ?? [], in: place)
            if let size = ruby["w:rubyPr"]?["w:hps"]?.value {
                for run in above where run["w:rPr"]?["w:sz"] == nil { run.making("w:rPr").children.append(OfficeNode("w:sz", ["w:val": size])) }
            }
            return [Self.mark("u")] + base + [Self.mark("v")] + above + [Self.mark("x")]
        }
        if !place.looks.isEmpty {
            let own = node.making("w:rPr"), named = styles.chain(own["w:rStyle"]?.value ?? "", "character")
            for look in place.looks where own[look.name] == nil && !named.contains(where: { $0["w:rPr"]?[look.name] != nil }) { own.children.append(look.copy) }
        }
        let says = node["w:rPr"], font = says?["w:rFonts"]?.attributes["w:ascii"] ?? ""
        if let highlight = says?["w:highlight"], says?["w:shd"] == nil, let color = Self.highlights[highlight.value ?? ""] {
            says?.children.append(OfficeNode("w:shd", ["w:val": "clear", "w:color": "auto", "w:fill": color]))
        }
        let isUnderlined = says?["w:u"].map { $0.value != "none" } ?? false
        var children: [OfficeNode] = []
        for child in node.children {
            switch child.name {
            case "w:tab": children += isUnderlined ? [Self.written("w"), child] : [child]
            case "w:lastRenderedPageBreak":
                if !place.isRunning, !place.isInside { children.append(Self.written("l")) }
            case "w:br":
                switch child.attributes["w:type"] {
                case "page": if !place.isRunning, !place.isInside { children.append(Self.written("b")) }
                case "column": if !place.isRunning, !place.isInside { children.append(Self.written("k")) }
                default: children.append(child)
                }
            case "w:noBreakHyphen": children.append(Self.words("\u{2011}"))
            case "w:softHyphen": children.append(Self.words("\u{AD}"))
            case "w:sym":
                let letter = child.attributes["w:char"].flatMap { UInt32($0, radix: 16) }.flatMap(Unicode.Scalar.init)
                if let letter, let sign = WordSigns.sign(letter, in: child.attributes["w:font"] ?? "") {
                    children.append(Self.words(sign))
                } else { children.append(child) }
            case "w:t":
                if WordSigns.isSigns(font) {
                    let text = child.text, plain = text.unicodeScalars.map { WordSigns.sign($0, in: font) ?? String($0) }.joined()
                    if plain != text {
                        children.append(Self.words(plain))
                        says?.children.removeAll { $0.name == "w:rFonts" }
                        continue
                    }
                }
                children.append(child)
            case "w:footnoteReference", "w:endnoteReference":
                children += note(child, in: place)
            case "w:drawing": children += drawing(child, in: place)
            case "mc:AlternateContent":
                let (chosen, isNew) = Self.chosen(child)
                for part in chosen.children {
                    for made in part.name == "w:drawing" ? drawing(part, in: place) : mendInside(part, place) {
                        // The converter reads a shape only where it is a choice.
                        children.append(isNew && made === part ? OfficeNode(child.name, child.attributes, [OfficeNode(chosen.name, chosen.attributes, [part])]) : made)
                    }
                }
            case "w:pict", "w:object": children += mendInside(child, place)
            case "w:annotationRef", "w:commentReference", "w:footnoteRef", "w:endnoteRef": break
            default: children.append(child)
            }
        }
        node.children = children
        return [node]
    }

    private mutating func mendInside(_ node: OfficeNode, _ place: Place) -> [OfficeNode] {
        for box in boxes(in: node) { box.children = mend(box.children, in: .init(isRunning: place.isRunning, isInside: true)) }
        return [node]
    }

    /// The words of the shapes in `node`, and not those of shapes in them.
    private func boxes(in node: OfficeNode) -> [OfficeNode] {
        node.name == "w:txbxContent" ? [node] : node.children.flatMap(boxes)
    }

    private static let highlights = [
        "yellow": "FFFF00", "green": "00FF00", "cyan": "00FFFF", "magenta": "FF00FF", "blue": "0000FF", "red": "FF0000", "darkBlue": "000080",
        "darkCyan": "008080", "darkGreen": "008000", "darkMagenta": "800080", "darkRed": "800000", "darkYellow": "808000", "darkGray": "808080",
        "lightGray": "C0C0C0", "black": "000000", "white": "FFFFFF",
    ]

    /// `PAGE` and `NUMPAGES` with a mark in place of the number Word last had
    /// there. A field is from its beginning to its end, over several runs, or
    /// is one element.
    private static func foldNumbers(in paragraph: OfficeNode) {
        func which(_ code: String) -> String? {
            switch code.split(separator: " ").first?.uppercased() {
            case "PAGE": "i"
            case "NUMPAGES", "SECTIONPAGES": "j"
            default: nil
            }
        }
        func fold(_ holder: OfficeNode) {
            var kept: [OfficeNode] = [], open: (at: Int, code: String, depth: Int)?
            for child in holder.children {
                if child.name == "w:fldSimple", let mark = which(child.attributes["w:instr"] ?? "") {
                    kept.append(OfficeNode("w:r", [:], [child.first(named: "w:rPr")?.copy, written(mark)].compactMap { $0 }))
                    continue
                }
                if ["w:hyperlink", "w:ins", "w:sdt", "w:sdtContent", "w:smartTag"].contains(child.name) { fold(child) }
                kept.append(child)
                guard child.name == "w:r" else { continue }
                for part in child.children {
                    if part.name == "w:instrText" { open?.code += part.text }
                    guard part.name == "w:fldChar" else { continue }
                    switch part.attributes["w:fldCharType"] {
                    case "begin": if open == nil { open = (kept.count - 1, "", 1) } else { open!.depth += 1 }
                    case "end":
                        guard open != nil else { break }
                        open!.depth -= 1
                        guard open!.depth == 0 else { break }
                        if let mark = which(open!.code) {
                            let runs = kept[open!.at...], look = runs.last { $0["w:t"] != nil } ?? runs.first
                            kept[open!.at...] = [OfficeNode("w:r", [:], [look?["w:rPr"]?.copy, written(mark)].compactMap { $0 })]
                        }
                        open = nil
                    default: break
                    }
                }
            }
            holder.children = kept
        }
        fold(paragraph)
    }

    // MARK: Notes

    /// The number of a note, and a mark at a footnote's for the note to be put
    /// on its page.
    private mutating func note(_ reference: OfficeNode, in place: Place) -> [OfficeNode] {
        let isFoot = reference.name == "w:footnoteReference", kind = isFoot ? "footnote" : "endnote"
        guard let id = reference.attributes["w:id"], let note = notes[kind]?[id], !place.isRunning else { return [] }
        let number: Int, name: String
        if isFoot {
            footnoteCount += 1
            (number, name) = (footnoteCount, String(footnoteCount))
        } else {
            number = endnotes.count { $0.attributes["first"] != nil } + 1
            name = Self.roman(number)
        }
        // One the person wrote a sign of their own for has it in its words.
        let isNamed = !(reference.attributes["w:customMarkFollows"].map { ["1", "true", "on"].contains($0) } ?? false)
        let own = note.copy
        if isNamed {
            own.visit { run in
                guard run.name == "w:r" else { return }
                run.children = run.children.map { $0.name == "w:footnoteRef" || $0.name == "w:endnoteRef" ? Self.words(name) : $0 }
            }
        }
        let written = mend(own.children, in: .init(isRunning: true))
        var made = isNamed ? [Self.words(name)] : []
        if isFoot {
            facts.notes.append(addPart(written))
            made.append(Self.written("n\(number - 1)"))
        } else {
            written.first?.attributes["first"] = "1"
            endnotes += written
        }
        return made
    }

    private static func roman(_ number: Int) -> String {
        var left = number, written = ""
        for (value, letters) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
            while left >= value {
                written += letters
                left -= value
            }
        }
        return written
    }

    // MARK: Pictures and shapes

    /// `node` between marks, where the converter leaves out how it lies.
    private mutating func drawing(_ node: OfficeNode, in place: Place) -> [OfficeNode] {
        _ = mendInside(node, place)
        guard let frame = node["wp:anchor"] ?? node["wp:inline"] else { return [node] }
        func emu(_ value: String?) -> Double? { OfficeNode.number(value).map { $0 / 12_700 } }
        var object = WordFacts.Object()
        object.isInline = frame.name == "wp:inline"
        object.width = emu(frame["wp:extent"]?.attributes["cx"]) ?? 0
        object.height = emu(frame["wp:extent"]?.attributes["cy"]) ?? 0
        if !object.isInline {
            for (name, from, at, align) in [
                ("wp:positionH", \WordFacts.Object.across, \WordFacts.Object.x, \WordFacts.Object.alignX),
                ("wp:positionV", \.down, \.y, \.alignY),
            ] {
                guard let said = frame[name] else { continue }
                object[keyPath: from] = said.attributes["relativeFrom"] ?? object[keyPath: from]
                object[keyPath: at] = emu(said["wp:posOffset"]?.text) ?? 0
                object[keyPath: align] = said["wp:align"]?.text
            }
            object.wrap = switch frame.children.first(where: { $0.name.hasPrefix("wp:wrap") })?.name {
            case "wp:wrapSquare", "wp:wrapTight", "wp:wrapThrough": "around"
            case "wp:wrapTopAndBottom": "past"
            default: nil
            }
            object.gap = ["distT", "distR", "distB", "distL"].map { emu(frame.attributes[$0]) ?? 0 }
            object.isBehind = ["1", "true"].contains(frame.attributes["behindDoc"])
            object.order = frame.number("relativeHeight") ?? 0
        }
        let content = frame["a:graphic"]?["a:graphicData"]?.children.first { !$0.name.isEmpty }
        object.isGroup = content?.name == "wpg:wgp" || content?.name == "wpc:wpc"
        if let shape = content, shape.name == "wps:wsp", shape["wps:txbx"] != nil {
            let says = shape["wps:bodyPr"]?.attributes ?? [:]
            object.inset = zip(["tIns", "rIns", "bIns", "lIns"], [3.6, 7.2, 3.6, 7.2]).map { emu(says[$0]) ?? $1 }
            object.stand = ["ctr": "center", "b": "bottom"][says["anchor"] ?? ""]
        }
        if let picture = content, picture.name == "pic:pic" {
            let cut = picture["pic:blipFill"]?["a:srcRect"]?.attributes ?? [:]
            let crop = ["t", "r", "b", "l"].map { (OfficeNode.number(cut[$0]) ?? 0) / 100_000 }
            if crop.contains(where: { $0 != 0 }), crop[0] + crop[2] < 1, crop[1] + crop[3] < 1 { object.crop = crop }
        }
        if let stands = (content?["pic:spPr"] ?? content?["wps:spPr"])?["a:xfrm"]?.attributes {
            object.turn = (OfficeNode.number(stands["rot"]) ?? 0) / 60_000
            if content?.name == "pic:pic" { object.flip = (["1", "true"].contains(stands["flipH"]) ? 1 : 0) + (["1", "true"].contains(stands["flipV"]) ? 2 : 0) }
        }
        // A picture in a line that is neither cut nor turned is right as it is.
        if object.isInline, content?.name == "pic:pic", object.crop == nil, object.turn == 0, object.flip == 0 { return [node] }
        let number = facts.objects.count
        facts.objects.append(object)
        return [Self.written("o\(number)"), node, Self.written("z")]
    }

    // MARK: Tables

    private mutating func mendTable(_ node: OfficeNode, in place: Place) {
        let says = node.making("w:tblPr"), chain = styles.chain(says["w:tblStyle"]?.value, "table")
        /// What the table says of `name`, itself or by its style.
        func said(_ name: String) -> OfficeNode? { says[name] ?? chain.lazy.compactMap { $0["w:tblPr"]?[name] }.first }
        let rows = node.children.flatMap(Self.rows), cells = rows.map(Self.cells)
        var table = WordFacts.Table()
        table.align = said("w:jc")?.value.map { ["start": "left", "end": "right"][$0] ?? $0 }
        if said("w:bidiVisual")?.isOn == true { table.isRightToLeft = true }
        table.indent = said("w:tblInd").flatMap { $0.attributes["w:type"] == "pct" ? nil : $0.points("w:w") } ?? 0
        for margins in ([says] + chain.compactMap { $0["w:tblPr"] }).reversed().compactMap({ $0["w:tblCellMar"] }) {
            table.padding = Self.padding(margins, or: table.padding)
        }
        table.columns = Self.columns(node["w:tblGrid"], cells)
        table.spans = Self.spans(cells)
        table.heads = rows.prefix { $0["w:trPr"]?["w:tblHeader"]?.isOn == true }.count
        table.whole = rows.indices.filter { rows[$0]["w:trPr"]?["w:cantSplit"]?.isOn == true }
        table.fixed = rows.enumerated().compactMap { index, row in
            guard let height = row["w:trPr"]?["w:trHeight"], height.attributes["w:hRule"] == "exact", let points = height.points("w:val") else { return nil }
            return [Double(index), points]
        }
        if says["w:tblBorders"] == nil, let borders = said("w:tblBorders") { says.children.append(borders.copy) }

        // How the style has the first row look, the last, and every other one.
        let look = says["w:tblLook"], bits = look?.value.flatMap { Int($0, radix: 16) } ?? 0x04A0
        func isOn(_ name: String, _ bit: Int) -> Bool { look?.attributes["w:\(name)"].map { ["1", "true", "on"].contains($0) } ?? (bits & bit != 0) }
        let ways = Dictionary(chain.reversed().flatMap { $0.all("w:tblStylePr") }.map { ($0.attributes["w:type"] ?? "", $0) }, uniquingKeysWith: { $1 })
        let heads = isOn("firstRow", 0x20) && ways["firstRow"] != nil ? 1 : 0, leads = isOn("firstColumn", 0x80) && ways["firstCol"] != nil ? 1 : 0
        let band = max(Int(said("w:tblStyleRowBandSize")?.number("w:val") ?? 1), 1)
        for (row, cells) in cells.enumerated() {
            var column = 0
            for (index, cell) in cells.enumerated() {
                // The nearest to one cell first.
                let looks = [
                    row == 0 && isOn("firstRow", 0x20) ? "firstRow" : nil, row == rows.count - 1 && isOn("lastRow", 0x40) ? "lastRow" : nil,
                    column == 0 && isOn("firstColumn", 0x80) ? "firstCol" : nil, index == cells.count - 1 && isOn("lastColumn", 0x100) ? "lastCol" : nil,
                    row >= heads && !isOn("noHBand", 0x200) ? ((row - heads) / band % 2 == 0 ? "band1Horz" : "band2Horz") : nil,
                    column >= leads && !isOn("noVBand", 0x400) ? ((column - leads) % 2 == 0 ? "band1Vert" : "band2Vert") : nil,
                ].compactMap { $0.flatMap { ways[$0] } }
                let own = cell.making("w:tcPr")
                for name in ["w:shd", "w:vAlign"] where own[name] == nil {
                    if let part = (looks + chain).lazy.compactMap({ $0["w:tcPr"]?[name] }).first { own.children.append(part.copy) }
                }
                for part in looks {
                    guard let borders = part["w:tcPr"]?["w:tcBorders"] else { continue }
                    if own["w:tcBorders"] == nil { own.children.append(OfficeNode("w:tcBorders")) }
                    WordStyles.fill(own["w:tcBorders"]!, from: borders)
                }
                if let margins = own["w:tcMar"] { table.paddings.append([Double(row), Double(index)] + Self.padding(margins, or: table.padding)) }
                var inside = place
                inside.cell = looks + chain
                cell.children = mend(cell.children, in: inside)
                column += Self.width(of: cell)
            }
        }
        // In its own first paragraph, before the marks of the tables in it.
        if let first = cells.first?.first?.first(named: "w:p") { Self.insert(Self.mark("t\(facts.tables.count)"), in: first) }
        facts.tables.append(table)
    }

    /// `node` as the first thing in `paragraph`.
    private static func insert(_ node: OfficeNode, in paragraph: OfficeNode) {
        paragraph.children.insert(node, at: paragraph.children.firstIndex { $0.name == "w:pPr" }.map { $0 + 1 } ?? 0)
    }

    /// A row, or those in something that holds rows, as a control does.
    private static func rows(in node: OfficeNode) -> [OfficeNode] {
        switch node.name {
        case "w:tr": [node]
        case "w:sdt", "w:sdtContent", "w:ins", "w:customXml": node.children.flatMap(rows)
        default: []
        }
    }

    private static func cells(in node: OfficeNode) -> [OfficeNode] {
        switch node.name {
        case "w:tc": [node]
        case "w:tr", "w:sdt", "w:sdtContent", "w:ins", "w:customXml": node.children.flatMap(cells)
        default: []
        }
    }

    /// How many columns a cell is over.
    private static func width(of cell: OfficeNode) -> Int { min(max(Int(cell["w:tcPr"]?["w:gridSpan"]?.number("w:val") ?? 1), 1), 100) }

    private static func padding(_ margins: OfficeNode, or before: [Double]) -> [Double] {
        zip(before, [["w:top"], ["w:right", "w:end"], ["w:bottom"], ["w:left", "w:start"]]).map { before, names in
            names.lazy.compactMap { margins[$0]?.points("w:w") }.first ?? before
        }
    }

    /// How wide the columns are. Some that write for Word leave it to the
    /// cells, and it is empty when neither says.
    private static func columns(_ grid: OfficeNode?, _ cells: [[OfficeNode]]) -> [Double] {
        let count = cells.map { $0.reduce(0) { $0 + width(of: $1) } }.max() ?? 0
        let said = grid?.all("w:gridCol").map { $0.points("w:w") ?? 0 } ?? []
        if said.count >= count, said.allSatisfy({ $0 > 0 }) { return said }
        for row in cells where row.count == count {
            let widths = row.map { cell -> Double in
                let size = cell["w:tcPr"]?["w:tcW"]
                return size?.attributes["w:type"] ?? "dxa" == "dxa" ? size?.points("w:w") ?? 0 : 0
            }
            if widths.allSatisfy({ $0 > 0 }) { return widths }
        }
        return []
    }

    /// The cells that go down over the rows after: each its row, which it is
    /// in it, and how many rows.
    private static func spans(_ cells: [[OfficeNode]]) -> [[Int]] {
        var open: [Int: [Int]] = [:], done: [[Int]] = []
        for (row, cells) in cells.enumerated() {
            var column = 0, goesOn: [Int: [Int]] = [:]
            for (index, cell) in cells.enumerated() {
                if let merge = cell["w:tcPr"]?["w:vMerge"] {
                    if merge.value != "restart", let above = open.removeValue(forKey: column) {
                        goesOn[column] = [above[0], above[1], above[2] + 1]
                    } else { goesOn[column] = [row, index, 1] }
                }
                column += width(of: cell)
            }
            done += open.values
            open = goesOn
        }
        return (done + open.values).filter { $0[2] > 1 }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
    }

    /// What a table's style says of a paragraph in a cell of it, where the
    /// paragraph and its own style say nothing.
    private func fillFromTable(_ paragraph: OfficeNode, _ place: Place) {
        for name in ["w:spacing", "w:jc"] {
            var said: [String: String] = [:]
            for part in place.cell { said.merge(part["w:pPr"]?[name]?.attributes ?? [:]) { near, _ in near } }
            for (attribute, value) in said {
                let main = attribute == "w:lineRule" ? "w:line" : attribute.replacing("Autospacing", with: "")
                guard styles.says(name, attribute, paragraph) == nil, styles.says(name, main, paragraph) == nil else { continue }
                let own = paragraph.making("w:pPr")
                if own[name] == nil { own.children.append(OfficeNode(name)) }
                own[name]!.attributes[attribute] = value
            }
        }
    }

    /// The same of its words, as a run's own properties.
    private func looks(of paragraph: OfficeNode, _ place: Place) -> [OfficeNode] {
        guard !place.cell.isEmpty else { return [] }
        let own = styles.chain(paragraph["w:pPr"]?["w:pStyle"]?.value, "paragraph")
        var looks: [String: OfficeNode] = [:]
        for part in place.cell { for said in part["w:rPr"]?.children ?? [] where looks[said.name] == nil { looks[said.name] = said } }
        return looks.values.filter { said in !own.contains { $0["w:rPr"]?[said.name] != nil } }
    }
}
