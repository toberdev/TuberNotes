import Foundation

/// What a document's styles say, each from those it is based on: `styles.xml`,
/// read as far as the system's converter leaves something of it out.
struct WordStyles {
    /// The most styles one is based on through others. Word stops at ten.
    private static let deepest = 20

    private let root: OfficeNode
    private let styles: [String: OfficeNode]
    /// The style of what names none, by kind.
    private let defaults: [String: String]
    /// Which it is, for telling two paragraphs' apart.
    private let order: [String: Int]

    init(_ root: OfficeNode) {
        self.root = root
        let all = root.all("w:style").filter { $0.attributes["w:styleId"] != nil }
        styles = Dictionary(all.map { ($0.attributes["w:styleId"]!, $0) }, uniquingKeysWith: { $1 })
        defaults = Dictionary(
            all.filter { ["1", "true", "on"].contains($0.attributes["w:default"]) }.map { ($0.attributes["w:type"] ?? "", $0.attributes["w:styleId"]!) },
            uniquingKeysWith: { $1 }
        )
        order = Dictionary(all.enumerated().map { ($1.attributes["w:styleId"]!, $0) }, uniquingKeysWith: { $1 })
    }

    /// The style `id` names, or the kind's own, and those it is based on, the
    /// nearest first.
    func chain(_ id: String?, _ kind: String) -> [OfficeNode] {
        var chain: [OfficeNode] = [], next = id.flatMap { styles[$0] == nil ? nil : $0 } ?? defaults[kind]
        while let id = next, let style = styles[id], chain.count < Self.deepest {
            chain.append(style)
            next = style["w:basedOn"]?.value
        }
        return chain
    }

    /// Which style a paragraph has, by number.
    func number(of paragraph: OfficeNode) -> Int {
        let id = paragraph["w:pPr"]?["w:pStyle"]?.value
        return (id.flatMap { order[$0] } ?? defaults["paragraph"].flatMap { order[$0] }) ?? -1
    }

    // MARK: Paragraphs

    /// What `paragraph` says of `name`, itself or by its style.
    func says(_ name: String, _ paragraph: OfficeNode) -> OfficeNode? {
        let own = paragraph["w:pPr"]
        return own?[name] ?? chain(own?["w:pStyle"]?.value, "paragraph").lazy.compactMap { $0["w:pPr"]?[name] }.first
    }

    func isOn(_ name: String, _ paragraph: OfficeNode) -> Bool { says(name, paragraph)?.isOn ?? false }

    /// The nearest that says `attribute` of `name`, which each may say part of.
    func says(_ name: String, _ attribute: String, _ paragraph: OfficeNode) -> String? {
        let own = paragraph["w:pPr"]
        return own?[name]?.attributes[attribute]
            ?? chain(own?["w:pStyle"]?.value, "paragraph").lazy.compactMap { $0["w:pPr"]?[name]?.attributes[attribute] }.first
    }

    /// The tab stops a paragraph has: its style's and its own, without those
    /// that one nearer takes away.
    func tabs(_ paragraph: OfficeNode) -> [OfficeNode] {
        let own = paragraph["w:pPr"], all = [own].compactMap { $0 } + chain(own?["w:pStyle"]?.value, "paragraph").compactMap { $0["w:pPr"] }
        var tabs: [String: OfficeNode] = [:]
        for tab in all.reversed().flatMap({ $0["w:tabs"]?.all("w:tab") ?? [] }) {
            guard let place = tab.attributes["w:pos"] else { continue }
            tabs[place] = tab.value == "clear" ? nil : tab
        }
        return Array(tabs.values)
    }

    // MARK: Defaults

    /// The document's defaults written into every style that is based on no
    /// other, since the converter leaves them out: the font, its size and the
    /// space between paragraphs, which most documents say nowhere else. What
    /// they leave open is Word's own, Times New Roman at 10 points.
    func bakeDefaults() {
        let defaults = root["w:docDefaults"]
        let run = defaults?["w:rPrDefault"]?["w:rPr"]?.copy ?? OfficeNode("w:rPr"), paragraph = defaults?["w:pPrDefault"]?["w:pPr"]
        Self.fill(run, from: OfficeNode("w:rPr", [:], [
            OfficeNode("w:rFonts", ["w:ascii": "Times New Roman", "w:hAnsi": "Times New Roman"]), OfficeNode("w:sz", ["w:val": "20"]),
        ]))
        var roots = root.all("w:style").filter { $0.attributes["w:type"] ?? "paragraph" == "paragraph" && $0["w:basedOn"].flatMap { styles[$0.value ?? ""] } == nil }
        if self.defaults["paragraph"] == nil {
            let normal = OfficeNode("w:style", ["w:type": "paragraph", "w:default": "1", "w:styleId": "TuberNormal"], [OfficeNode("w:name", ["w:val": "Normal"])])
            root.children.append(normal)
            roots.append(normal)
        }
        for style in roots {
            if let paragraph { Self.fill(style.making("w:pPr"), from: paragraph) }
            Self.fill(style.making("w:rPr"), from: run)
        }
    }

    /// Adds to `node` what `other` says and it doesn't.
    static func fill(_ node: OfficeNode, from other: OfficeNode) {
        for part in other.children where !part.name.isEmpty {
            guard let own = node[part.name] else {
                node.children.append(part.copy)
                continue
            }
            let said = own.attributes
            for (name, value) in part.attributes where said[name] == nil {
                // These say one thing in two ways, and the one there wins.
                guard !(rivals[name] ?? []).contains(where: { said[$0] != nil }) else { continue }
                if part.name == "w:rFonts" || part.name == "w:spacing" || part.name == "w:ind" { own.attributes[name] = value }
            }
        }
    }

    private static let rivals: [String: [String]] = [
        "w:ascii": ["w:asciiTheme"], "w:asciiTheme": ["w:ascii"], "w:hAnsi": ["w:hAnsiTheme"], "w:hAnsiTheme": ["w:hAnsi"],
        "w:eastAsia": ["w:eastAsiaTheme"], "w:eastAsiaTheme": ["w:eastAsia"], "w:cs": ["w:cstheme"], "w:cstheme": ["w:cs"], "w:lineRule": ["w:line"],
        "w:left": ["w:start"], "w:start": ["w:left"], "w:right": ["w:end"], "w:end": ["w:right"], "w:hanging": ["w:firstLine"], "w:firstLine": ["w:hanging"],
    ]
}
