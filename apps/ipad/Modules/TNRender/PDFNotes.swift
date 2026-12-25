import CoreGraphics
import Foundation

/// What someone put on a PDF's page in another app: typed notes, highlights,
/// drawings, stamps, and what a form was filled in with. A PDF keeps these
/// beside the page and not in it, and `drawPDFPage` leaves them out.
///
/// Each carries a drawing of its own, its appearance, which CoreGraphics
/// draws only as part of a page. So the page's appearances are written out as
/// one page of a small PDF, at the places the file gives them, and that page
/// is drawn over this one. A highlight with no appearance is its color over
/// the words. Links are `PDFGuide`'s, and pop-up notes, which show only when
/// opened, are left out.
enum PDFNotes {
    /// More than any real page has. A file that says otherwise is not
    /// followed further.
    static let mostNotes = 2_000

    /// Draws `page`'s notes in a context that is in the page's own space.
    static func draw(on page: CGPDFPage, in context: CGContext) {
        guard let marks = page.dictionary?.array("Annots") else { return }
        var pictures: [(form: CGPDFStreamRef, place: CGAffineTransform)] = []
        var highlights: [CGPDFDictionaryRef] = []
        for position in 0..<min(CGPDFArrayGetCount(marks), mostNotes) {
            var mark: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(marks, position, &mark), let mark, let kind = mark.name("Subtype"),
                  kind != "Link", kind != "Popup", !mark.isHiddenMark
            else { continue }
            if let form = appearance(of: mark) {
                if let place = place(of: form, for: mark) { pictures.append((form, place)) }
            } else if kind == "Highlight" {
                highlights.append(mark)
            }
        }
        guard !pictures.isEmpty || !highlights.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        var box = page.getBoxRect(.cropBox)
        if box.isNull || box.isEmpty { box = page.getBoxRect(.mediaBox) }
        context.clip(to: box)
        for highlight in highlights { fill(highlight, in: context) }
        guard !pictures.isEmpty, let provider = CGDataProvider(data: PDFCopy.page(of: pictures, box: box) as CFData),
              let drawn = CGPDFDocument(provider)?.page(at: 1)
        else { return }
        context.drawPDFPage(drawn)
    }

    /// How the note looks when nothing is pressing on it: one drawing, or the
    /// one for the state it is in, as a ticked box has.
    private static func appearance(of mark: CGPDFDictionaryRef) -> CGPDFStreamRef? {
        guard let looks = mark.dictionary("AP") else { return nil }
        if let form = looks.stream("N") { return form }
        guard let states = looks.dictionary("N"), let state = mark.name("AS") else { return nil }
        return states.stream(state)
    }

    /// What takes the drawing's box to the note's rectangle on the page
    /// (ISO 32000-1, 12.5.5). The drawing's own matrix is applied as it is
    /// drawn.
    private static func place(of form: CGPDFStreamRef, for mark: CGPDFDictionaryRef) -> CGAffineTransform? {
        guard let details = CGPDFStreamGetDictionary(form), let rect = mark.array("Rect")?.numbers(4), let box = details.array("BBox")?.numbers(4) else { return nil }
        let turn = details.array("Matrix")?.numbers(6).map { CGAffineTransform(a: $0[0], b: $0[1], c: $0[2], d: $0[3], tx: $0[4], ty: $0[5]) }
        let target = CGRect(x: rect[0], y: rect[1], width: rect[2] - rect[0], height: rect[3] - rect[1]).standardized
        let shown = CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]).standardized.applying(turn ?? .identity)
        guard shown.width > 0, shown.height > 0, target.width > 0, target.height > 0 else { return nil }
        let across = target.width / shown.width, down = target.height / shown.height
        return CGAffineTransform(a: across, b: 0, c: 0, d: down, tx: target.minX - shown.minX * across, ty: target.minY - shown.minY * down)
    }

    private static func fill(_ mark: CGPDFDictionaryRef, in context: CGContext) {
        guard let quads = mark.array("QuadPoints"), let color = color(of: mark) else { return }
        context.setBlendMode(.multiply)
        context.setFillColor(color)
        for start in stride(from: 0, to: min(CGPDFArrayGetCount(quads), 8 * mostNotes) - 7, by: 8) {
            guard let at = quads.numbers(8, from: start) else { continue }
            // Written as two rows, each from the left.
            context.addLines(between: [CGPoint(x: at[0], y: at[1]), CGPoint(x: at[2], y: at[3]), CGPoint(x: at[6], y: at[7]), CGPoint(x: at[4], y: at[5])])
            context.closePath()
            context.fillPath()
        }
    }

    /// Nil for none, which the format calls transparent.
    private static func color(of mark: CGPDFDictionaryRef) -> CGColor? {
        var opacity: CGPDFReal = 1
        CGPDFDictionaryGetNumber(mark, "CA", &opacity)
        guard let parts = mark.array("C") else { return nil }
        return switch CGPDFArrayGetCount(parts) {
        case 1: parts.numbers(1).map { CGColor(gray: $0[0], alpha: opacity) }
        case 3: parts.numbers(3).map { CGColor(srgbRed: $0[0], green: $0[1], blue: $0[2], alpha: opacity) }
        case 4: parts.numbers(4).map { CGColor(genericCMYKCyan: $0[0], magenta: $0[1], yellow: $0[2], black: $0[3], alpha: opacity) }
        default: nil
        }
    }
}

/// Drawings out of one PDF, and all they use, written as a PDF of one page.
private struct PDFCopy {
    /// A drawing uses its fonts, its pictures and other drawings, so a few
    /// levels and a few hundred things. Past these the rest is left out.
    private static let deepest = 40, mostObjects = 20_000

    /// Each object's bytes, the first being object 1.
    private var objects: [Data] = [Data(), Data(), Data(), Data()]
    /// What has a number already: a font two drawings share is written once,
    /// and what refers to itself ends.
    private var numbers: [OpaquePointer: Int] = [:]

    static func page(of forms: [(form: CGPDFStreamRef, place: CGAffineTransform)], box: CGRect) -> Data {
        var copy = PDFCopy()
        var names = "", content = ""
        for (index, item) in forms.enumerated() {
            guard let number = copy.number(of: item.form, depth: 0) else { continue }
            names += "/N\(index) \(number) 0 R "
            let m = item.place
            content += "q \([m.a, m.b, m.c, m.d, m.tx, m.ty].map(text).joined(separator: " ")) cm /N\(index) Do Q\n"
        }
        let edges = [box.minX, box.minY, box.maxX, box.maxY].map(text).joined(separator: " ")
        copy.objects[0] = Data("<</Type/Catalog/Pages 2 0 R>>".utf8)
        copy.objects[1] = Data("<</Type/Pages/Kids[3 0 R]/Count 1>>".utf8)
        copy.objects[2] = Data("<</Type/Page/Parent 2 0 R/MediaBox[\(edges)]/Contents 4 0 R/Resources<</XObject<<\(names)>>>>>>".utf8)
        copy.objects[3] = Data("<</Length \(content.utf8.count)>>stream\n\(content)\nendstream".utf8)
        return copy.file()
    }

    private func file() -> Data {
        var file = Data("%PDF-1.7\n".utf8), places: [Int] = []
        for (index, object) in objects.enumerated() {
            places.append(file.count)
            file.append(Data("\(index + 1) 0 obj\n".utf8))
            file.append(object)
            file.append(Data("\nendobj\n".utf8))
        }
        let table = file.count
        var end = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for place in places { end += String(repeating: "0", count: max(0, 10 - String(place).count)) + "\(place) 00000 n \n" }
        end += "trailer\n<</Size \(objects.count + 1)/Root 1 0 R>>\nstartxref\n\(table)\n%%EOF\n"
        file.append(Data(end.utf8))
        return file
    }

    private mutating func reserve(_ source: OpaquePointer) -> Int? {
        guard objects.count < Self.mostObjects else { return nil }
        objects.append(Data("null".utf8))
        numbers[source] = objects.count
        return objects.count
    }

    private mutating func number(of stream: CGPDFStreamRef, depth: Int) -> Int? {
        let source = stream.rawValue
        if let number = numbers[source] { return number }
        guard depth < Self.deepest, let details = CGPDFStreamGetDictionary(stream), let number = reserve(source) else { return nil }
        // Its bytes come unpacked, but for a photo's, which stay as they are.
        var format = CGPDFDataFormat.raw
        guard let bytes = CGPDFStreamCopyData(stream, &format) as Data? else { return number }
        var object = Data("<<".utf8)
        object.append(entries(of: details, without: ["Length", "Filter", "DecodeParms", "F", "FFilter", "FDecodeParms", "DL"], depth: depth))
        let packing = switch format {
        case .jpegEncoded: "/Filter/DCTDecode"
        case .JPEG2000: "/Filter/JPXDecode"
        default: ""
        }
        object.append(Data("\(packing)/Length \(bytes.count)>>stream\n".utf8))
        object.append(bytes)
        object.append(Data("\nendstream".utf8))
        objects[number - 1] = object
        return number
    }

    private mutating func number(of dictionary: CGPDFDictionaryRef, depth: Int) -> Int? {
        let source = dictionary.rawValue
        if let number = numbers[source] { return number }
        guard depth < Self.deepest, let number = reserve(source) else { return nil }
        objects[number - 1] = Data("<<".utf8) + entries(of: dictionary, without: [], depth: depth) + Data(">>".utf8)
        return number
    }

    /// Everything in `dictionary` but `without`, and but the ways back up to
    /// the page and the whole file.
    private mutating func entries(of dictionary: CGPDFDictionaryRef, without: Set<String>, depth: Int) -> Data {
        var found: [(key: String, value: CGPDFObjectRef)] = []
        CGPDFDictionaryApplyBlock(dictionary, { key, value, _ in
            found.append((String(cString: key), value))
            return true
        }, nil)
        var written = Data()
        for (key, value) in found where !without.contains(key) && !["P", "Parent", "StructParent", "StructParents", "Metadata", "PieceInfo"].contains(key) {
            guard let value = self.value(value, depth: depth + 1) else { continue }
            written.append(Data(Self.name(Array(key.utf8)).utf8))
            written.append(Data(" ".utf8))
            written.append(value)
        }
        return written
    }

    private mutating func value(_ object: CGPDFObjectRef, depth: Int) -> Data? {
        switch CGPDFObjectGetType(object) {
        case .boolean:
            var value: CGPDFBoolean = 0
            guard CGPDFObjectGetValue(object, .boolean, &value) else { return nil }
            return Data((value == 0 ? "false" : "true").utf8)
        case .integer:
            var value: CGPDFInteger = 0
            guard CGPDFObjectGetValue(object, .integer, &value) else { return nil }
            return Data(String(value).utf8)
        case .real:
            var value: CGPDFReal = 0
            guard CGPDFObjectGetValue(object, .real, &value) else { return nil }
            return Data(Self.text(value).utf8)
        case .name:
            var value: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(object, .name, &value), let value else { return nil }
            return Data(Self.name(UnsafeBufferPointer(start: value, count: strlen(value)).map { UInt8(bitPattern: $0) }).utf8)
        case .string:
            var value: CGPDFStringRef?
            guard CGPDFObjectGetValue(object, .string, &value), let value, let start = CGPDFStringGetBytePtr(value) else { return nil }
            let bytes = UnsafeBufferPointer(start: start, count: CGPDFStringGetLength(value))
            return Data("<\(bytes.map(Self.hex).joined())>".utf8)
        case .array:
            var value: CGPDFArrayRef?
            guard depth < Self.deepest, CGPDFObjectGetValue(object, .array, &value), let value else { return nil }
            var written = Data("[".utf8)
            for index in 0..<CGPDFArrayGetCount(value) {
                var item: CGPDFObjectRef?
                // Its place is what an entry is known by, so one that can't
                // be written still has it.
                let part = CGPDFArrayGetObject(value, index, &item) ? item.flatMap { self.value($0, depth: depth + 1) } : nil
                written.append(part ?? Data("null".utf8))
                written.append(Data(" ".utf8))
            }
            return written + Data("]".utf8)
        case .dictionary:
            var value: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(object, .dictionary, &value), let value else { return nil }
            return number(of: value, depth: depth).map { Data("\($0) 0 R".utf8) }
        case .stream:
            var value: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &value), let value else { return nil }
            return number(of: value, depth: depth).map { Data("\($0) 0 R".utf8) }
        default:
            return nil
        }
    }

    /// A number with no exponent, which the format has none of.
    private static func text(_ number: CGFloat) -> String {
        guard number.isFinite, abs(number) < 1e15 else { return "0" }
        let whole = number.rounded()
        if whole == number { return String(Int(whole)) }
        return String(format: "%.8f", locale: Locale(identifier: "en_US_POSIX"), Double(number))
    }

    private static func hex(_ byte: UInt8) -> String { String(byte >> 4, radix: 16) + String(byte & 15, radix: 16) }

    private static func name(_ bytes: [UInt8]) -> String {
        "/" + bytes.map { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "."), UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "+"): String(UnicodeScalar(byte))
            default: "#" + hex(byte)
            }
        }.joined()
    }
}
