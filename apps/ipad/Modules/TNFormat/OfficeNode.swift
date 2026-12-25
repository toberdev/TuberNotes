import Foundation

/// An element of a part's XML, or some of its words, to be changed and
/// written again. Everything keeps the name it is written with, prefix and
/// all: Word writes `w:p`, and so does everything that writes for Word.
final class OfficeNode {
    private static let deepest = 256

    /// Empty for words.
    var name: String
    var attributes: [String: String]
    var children: [OfficeNode]
    var words: String

    init(_ name: String, _ attributes: [String: String] = [:], _ children: [OfficeNode] = []) {
        self.name = name
        self.attributes = attributes
        self.children = children
        words = ""
    }

    init(words: String) {
        name = ""
        attributes = [:]
        children = []
        self.words = words
    }

    /// Nil when `xml` isn't.
    static func read(_ xml: Data) -> OfficeNode? {
        let reader = Reader(), parser = XMLParser(data: xml)
        parser.delegate = reader
        return parser.parse() ? reader.root : nil
    }

    // MARK: Finding

    /// The first child of that name.
    subscript(_ name: String) -> OfficeNode? { children.first { $0.name == name } }

    func all(_ name: String) -> [OfficeNode] { children.filter { $0.name == name } }

    /// What Word says most things with.
    var value: String? { attributes["w:val"] }

    /// Whether a thing Word turns on and off is on: naming it does.
    var isOn: Bool { !["0", "false", "off", "none"].contains(value ?? "") }

    func number(_ name: String) -> Double? { Self.number(attributes[name]) }

    /// Nil for what no length or count is, which a file may still say.
    static func number(_ said: String?) -> Double? { said.flatMap(Double.init).flatMap { abs($0) < 1e9 ? $0 : nil } }

    /// A length in points, from the twentieths of one Word writes.
    func points(_ name: String) -> Double? { number(name).map { $0 / 20 } }

    /// Whether `isMeant` of this or anything in it.
    func contains(_ isMeant: (OfficeNode) -> Bool) -> Bool { isMeant(self) || children.contains { $0.contains(isMeant) } }

    /// The first in it that `isMeant`, itself included.
    func first(_ isMeant: (OfficeNode) -> Bool) -> OfficeNode? {
        if isMeant(self) { return self }
        for child in children { if let found = child.first(isMeant) { return found } }
        return nil
    }

    func first(named name: String) -> OfficeNode? { first { $0.name == name } }

    /// All its words, one after another.
    var text: String { children.reduce(words) { $0 + $1.text } }

    // MARK: Changing

    var copy: OfficeNode {
        let copy = OfficeNode(name, attributes, children.map(\.copy))
        copy.words = words
        return copy
    }

    /// The child of that name, made as the first when there is none: what a
    /// thing says of itself comes before what is in it.
    func making(_ name: String) -> OfficeNode {
        if let child = self[name] { return child }
        let child = OfficeNode(name)
        children.insert(child, at: 0)
        return child
    }

    /// Everything in it, itself included, in the order it is written.
    func visit(_ body: (OfficeNode) -> Void) {
        body(self)
        for child in children { child.visit(body) }
    }

    // MARK: Writing

    var xml: Data {
        var out = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
        write(into: &out)
        return Data(out.utf8)
    }

    func write(into out: inout String) {
        guard !name.isEmpty else { return out += Self.escaped(words) }
        out += "<\(name)"
        for (name, value) in attributes.sorted(by: { $0.key < $1.key }) { out += " \(name)=\"\(Self.escaped(value))\"" }
        guard !children.isEmpty else { return out += "/>" }
        out += ">"
        for child in children { child.write(into: &out) }
        out += "</\(name)>"
    }

    private static func escaped(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == 0x26 || $0 == 0x3C || $0 == 0x3E || $0 == 0x22 || $0 < 0x20 }) else { return text }
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\n", "\t", "\r": out += "&#\(scalar.value);"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private(set) var root: OfficeNode?
        private var open: [OfficeNode] = []
        private var words = ""

        private func takeWords() {
            guard !words.isEmpty else { return }
            open.last?.children.append(OfficeNode(words: words))
            words = ""
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            // Everything that reads a tree goes down it by calling itself. A
            // table in a table in a table is about thirty deep.
            guard open.count < OfficeNode.deepest else { return parser.abortParsing() }
            takeWords()
            let node = OfficeNode(name, attributes)
            if let last = open.last { last.children.append(node) } else { root = root ?? node }
            open.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            takeWords()
            open.removeLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { words += string }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { words += String(decoding: data, as: UTF8.self) }
    }
}
