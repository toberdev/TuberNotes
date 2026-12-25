import Foundation

/// A slide's XML, changed where the system's converter would lose something
/// of it (iPadOS 27.0).
///
/// Only the text is changed and nothing is moved, so what is done here is done
/// to the XML as it is written rather than to a tree read from it.
package enum SlideMarkup {
    /// The deck's XML either side of its list of slides, and each slide's
    /// entry in that list.
    static func list(in xml: String) -> (before: Substring, slides: [Substring], after: Substring) {
        guard let list = xml.firstMatch(of: #/(<(?:\w+:)?sldIdLst\b[^>]*>)(.*?)</(?:\w+:)?sldIdLst>/#.dotMatchesNewlines()) else { return (xml[...], [], "") }
        let slides = list.output.2.matches(of: #/<(?:\w+:)?sldId\b(?:[^>]*/>|[^>]*>.*?</(?:\w+:)?sldId>)/#.dotMatchesNewlines()).map(\.output)
        return (xml[..<list.output.2.startIndex], slides, xml[list.output.2.endIndex...])
    }

    /// `xml` with ordinary letters for Unicode's mathematical ones, U+1D400
    /// to U+1D7FF, as in `TNF-𝛼`. The converter loses every slide that has
    /// one, and Unicode says which letter each is a style of.
    static func plainLetters(_ xml: String) -> String {
        guard xml.unicodeScalars.contains(where: { 0x1D400...0x1D7FF ~= $0.value }) else { return xml }
        var plain = String.UnicodeScalarView()
        for scalar in xml.unicodeScalars {
            if 0x1D400...0x1D7FF ~= scalar.value {
                plain += String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars
            } else {
                plain.append(scalar)
            }
        }
        return String(plain)
    }

    /// The relations of a slide with those to another slide made ones to an
    /// address, `linkScheme` and what `target` says of it. The other slide is
    /// not in a deck of one, and without it the converter leaves out the box
    /// that the link is in.
    static func outward(_ relations: String, _ target: (Substring) -> Int?) -> String {
        relations.replacing(#/<(?:\w+:)?Relationship\b[^>]*>/#) { relation in
            let relation = relation.output
            guard let type = relation.firstMatch(of: #/\bType="([^"]*/)slide"/#)?.output.1, let id = relation.firstMatch(of: #/\bId="([^"]*)"/#)?.output.1,
                  let to = relation.firstMatch(of: #/\bTarget="([^"]*)"/#)?.output.1 else { return String(relation) }
            let tag = relation.dropFirst().prefix { $0 != " " && !$0.isNewline }, end = relation.hasSuffix("/>") ? "/>" : ">"
            return #"<\#(tag) Id="\#(id)" Type="\#(type)hyperlink" Target="\#(linkScheme):\#(target(to) ?? 0)" TargetMode="External"\#(end)"#
        }
    }

    /// `xml` with those links plain ones, as an address's are.
    static func plainLinks(_ xml: String) -> String { xml.replacing(#/ action="ppaction://hlinksldjump"/#, with: "") }

    static let linkScheme = "slide"

    // MARK: Marks

    /// What opens and closes a mark: two of the characters Unicode leaves to
    /// anyone's use, so no deck's own words are taken for one.
    package static let open = "\u{E5C0}", close = "\u{E5C1}"

    /// `xml` with a mark in its words wherever the converter leaves out how
    /// something stands, for the page it makes to be put right by
    /// (`OfficePrinter`). A mark is a letter and two numbers:
    ///
    /// - `b`: raised or lowered, as the 2 of x² is, by thousandths of a
    ///   percent of its size.
    /// - `f`: shrunk to fit its box, to so much of its size, and its lines
    ///   closer by so much, in thousandths of a percent.
    /// - `h`: in a box as tall as they are, and 1 if they may go on past its
    ///   side instead of onto another line.
    /// - `r`: turned, in sixty-thousandths of a degree: by so much with its
    ///   box, and by so much more in it, as a label up the side of a graph is.
    /// - `p`: the picture after it is turned, and is flipped: 1 for left to
    ///   right, 2 for top to bottom, 3 for both.
    static func marked(_ xml: String) -> String {
        var marked = "", copied = xml.startIndex, shape: Shape?, picture: (start: Substring.Index, prefix: Substring, place: Place?)?, raised = 0
        func write(_ text: String, at place: Range<Substring.Index>) {
            marked += xml[copied..<place.lowerBound] + text
            copied = place.upperBound
        }
        // One tag after another, so that no XML takes longer than its length.
        for tag in xml.matches(of: #/<(/?)(\w+:)?(\w+)([^>]*)>/#) {
            let (_, slash, prefix, name, says) = tag.output, isOpening = slash.isEmpty
            switch (String(name), isOpening) {
            case ("sp", true): shape = Shape()
            case ("pic", true): picture = (tag.range.lowerBound, prefix ?? "", nil)
            case ("xfrm", true):
                let place = Place(says, tag: tag.range, prefix: prefix ?? "")
                if picture != nil { picture!.place = picture!.place ?? place }
                if shape != nil { shape!.place = shape!.place ?? place }
            case ("bodyPr", true):
                shape?.side = ["vert": 5_400_000, "vert270": 16_200_000][attribute("vert", in: says) ?? ""] ?? 0
                shape?.runsOn = attribute("wrap", in: says) == "none"
            case ("spAutoFit", true): shape?.isAsTallAsItsWords = true
            case ("normAutofit", true):
                shape?.scale = number("fontScale", in: says) ?? 100_000
                shape?.closer = number("lnSpcReduction", in: says) ?? 0
            case ("rPr", true): raised = number("baseline", in: says) ?? 0
            case ("t", true) where !says.hasSuffix("/"):
                let place = tag.range.upperBound..<tag.range.upperBound
                if raised != 0 {
                    // A table's words are in no shape.
                    if shape == nil { write(mark("b", raised, 0), at: place) } else { shape!.marks.append((place, mark("b", raised, 0))) }
                }
                if shape != nil { shape!.words = shape!.words ?? place }
                raised = 0
            case ("sp", false):
                for (place, text) in shape?.edits ?? [] { write(text, at: place) }
                shape = nil
            case ("pic", false):
                if let picture, let place = picture.place, place.turn != 0 || place.flips != 0 {
                    // Nothing in a picture has words, so its mark is a box of
                    // its own.
                    let (p, a) = (picture.prefix, place.prefix)
                    write("""
                        <\(p)sp><\(p)nvSpPr><\(p)cNvPr id="0" name=""/><\(p)cNvSpPr/><\(p)nvPr/></\(p)nvSpPr><\(p)spPr/><\(p)txBody><\(a)bodyPr/>\
                        <\(a)p><\(a)r><\(a)t>\(mark("p", place.turn, place.flips))</\(a)t></\(a)r></\(a)p></\(p)txBody></\(p)sp>
                        """, at: picture.start..<picture.start)
                }
                picture = nil
            default: break
            }
        }
        return marked + xml[copied...]
    }

    /// What a shape says of how it and its words stand.
    private struct Shape {
        var place: Place?
        /// Where its first words begin.
        var words: Range<Substring.Index>?
        var side = 0
        var scale = 100_000
        var closer = 0
        var runsOn = false
        var isAsTallAsItsWords = false
        var marks: [(Range<Substring.Index>, String)] = []

        /// What to write in it and over what, in order.
        var edits: [(Range<Substring.Index>, String)] {
            var edits = marks
            if let words {
                if scale != 100_000 || closer != 0 { edits.append((words, mark("f", scale, closer))) }
                if isAsTallAsItsWords { edits.append((words, mark("h", runsOn ? 1 : 0, 0))) }
                if place?.turn ?? 0 != 0 || side != 0 { edits.append((words, mark("r", place?.turn ?? 0, side))) }
            }
            // The converter turns a shape and then flips it, where the format
            // says to flip it and then turn it.
            if let place, place.turn != 0, place.flips == 1 || place.flips == 2 {
                edits.append((place.tag, "<\(place.prefix)xfrm\(place.says.replacing(#/\brot="-?\d+"/#, with: "rot=\"\(-place.turn)\""))>"))
            }
            return edits.sorted { $0.0.lowerBound < $1.0.lowerBound }
        }
    }

    /// How a shape or a picture stands.
    private struct Place {
        let tag: Range<Substring.Index>
        /// What the elements of a drawing are called by, `a:` nearly always.
        let prefix: Substring
        let says: Substring
        let turn: Int
        let flips: Int

        init(_ says: Substring, tag: Range<Substring.Index>, prefix: Substring) {
            self.says = says
            self.tag = tag
            self.prefix = prefix
            turn = (number("rot", in: says) ?? 0) % 21_600_000
            flips = (["1", "true"].contains(attribute("flipH", in: says)) ? 1 : 0) + (["1", "true"].contains(attribute("flipV", in: says)) ? 2 : 0)
        }
    }

    private static func attribute(_ name: String, in tag: Substring) -> String? {
        guard let start = tag.firstRange(of: " \(name)=\"")?.upperBound else { return nil }
        return String(tag[start...].prefix { $0 != "\"" })
    }

    private static func number(_ name: String, in tag: Substring) -> Int? { attribute(name, in: tag).flatMap { Int($0) } }

    private static func mark(_ kind: String, _ first: Int, _ second: Int) -> String { "\(open)\(kind)\(first),\(second)\(close)" }
}
