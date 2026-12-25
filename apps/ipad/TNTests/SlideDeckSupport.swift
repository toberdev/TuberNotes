import Foundation
@testable import TNFormat

/// A PowerPoint deck made here, as PowerPoint writes one and no larger than
/// the system needs to draw it. Nobody's slides are in the repository. Both
/// test bundles build it.
struct DeckFixture {
    struct Slide {
        var shapes: [String] = []
        var isHidden = false
        /// What it refers to besides its layout, by the name it uses:
        /// the last word of the type, the target, and whether it is outside.
        var relations: [(id: String, kind: String, target: String, isOutside: Bool)] = []
        var background = ""

        init(_ shapes: String..., isHidden: Bool = false) {
            self.shapes = shapes
            self.isHidden = isHidden
        }
    }

    var slides: [Slide]
    /// In points.
    var size: (width: Double, height: Double) = (960, 540)
    /// More parts, by their paths.
    var parts: [String: Data] = [:]
    /// The deck's own part, for what isn't one.
    var root = "p:presentation"
    /// Parts left out.
    var missing: Set<String> = []

    init(_ slides: Slide...) { self.slides = slides }

    static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let names = """
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="\(office)" \
        xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
        """
    private static let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
    private static let group = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>"

    /// Where something is on a slide, in points, with what else is said of it.
    static func place(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ more: String = "") -> String {
        func emu(_ points: Double) -> Int { Int(points * 12_700) }
        return #"<a:xfrm\#(more)><a:off x="\#(emu(x))" y="\#(emu(y))"/><a:ext cx="\#(emu(width))" cy="\#(emu(height))"/></a:xfrm>"#
    }

    /// Some words in one style: `says` is in the run's own properties, and
    /// `inside` what they hold.
    static func run(_ text: String, _ says: String = "", inside: String = "") -> String {
        #"<a:r><a:rPr lang="en-US" sz="2400"\#(says)>\#(inside)</a:rPr><a:t>\#(text)</a:t></a:r>"#
    }

    static func box(_ runs: String..., at place: String, fill: String? = nil, body: String = "<a:bodyPr/>") -> String {
        let fill = fill.map { #"<a:solidFill><a:srgbClr val="\#($0)"/></a:solidFill>"# } ?? "<a:noFill/>"
        return """
            <p:sp><p:nvSpPr><p:cNvPr id="2" name="Box"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(place)<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>\(fill)</p:spPr>\
            <p:txBody>\(body)<a:lstStyle/><a:p>\(runs.joined())</a:p></p:txBody></p:sp>
            """
    }

    /// The picture the slide calls `id`, or one kept elsewhere.
    static func picture(_ id: String, at place: String, isLinked: Bool = false) -> String {
        """
        <p:pic><p:nvPicPr><p:cNvPr id="3" name="Picture"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>\
        <p:blipFill><a:blip r:\(isLinked ? "link" : "embed")="\(id)"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>\
        <p:spPr>\(place)<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>
        """
    }

    /// The path of slide `index`, from 0. The files are numbered backwards, so
    /// a reader that goes by their names and not by the deck's list shows it.
    func part(_ index: Int) -> String { "ppt/slides/slide\(slides.count - index).xml" }

    private static func relations(_ all: [(id: String, kind: String, target: String, isOutside: Bool)]) -> String {
        head + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"# + all.map {
            #"<Relationship Id="\#($0.id)" Type="\#(office)/\#($0.kind)" Target="\#($0.target)"\#($0.isOutside ? #" TargetMode="External""# : "")/>"#
        }.joined() + "</Relationships>"
    }

    var files: [(name: String, data: Data)] {
        func content(_ kind: String) -> String { "application/vnd.openxmlformats-officedocument.\(kind)+xml" }
        var written: [(String, String)] = [], types = "", listed: [(id: String, kind: String, target: String, isOutside: Bool)] = [
            ("rId1", "slideMaster", "slideMasters/slideMaster1.xml", false), ("rId2", "theme", "theme/theme1.xml", false),
        ]
        for (index, slide) in slides.enumerated() {
            let path = part(index), name = path.split(separator: "/").last!
            listed.append(("rId\(index + 10)", "slide", "slides/\(name)", false))
            types += #"<Override PartName="/\#(path)" ContentType="\#(content("presentationml.slide"))"/>"#
            written.append((path, Self.head + """
                <p:sld \(Self.names)\(slide.isHidden ? #" show="0""# : "")><p:cSld>\(slide.background)<p:spTree>\(Self.group)\(slide.shapes.joined())</p:spTree></p:cSld>\
                <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
                """))
            written.append(("ppt/slides/_rels/\(name).rels", Self.relations([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml", false)] + slide.relations)))
        }
        let map = #"<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>"#
        let list = slides.isEmpty ? "" : "<p:sldIdLst>" + slides.indices.map { #"<p:sldId id="\#(256 + $0)" r:id="rId\#($0 + 10)"/>"# }.joined() + "</p:sldIdLst>"
        let fill = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        written += [
            ("ppt/presentation.xml", Self.head + """
                <\(root) \(Self.names)><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>\(list)\
                <p:sldSz cx="\(Int(size.width * 12_700))" cy="\(Int(size.height * 12_700))"/><p:notesSz cx="6858000" cy="9144000"/></\(root)>
                """),
            ("ppt/_rels/presentation.xml.rels", Self.relations(listed)),
            ("ppt/slideMasters/slideMaster1.xml", Self.head + """
                <p:sldMaster \(Self.names)><p:cSld><p:bg><p:bgPr><a:solidFill><a:schemeClr val="bg1"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>\(Self.group)</p:spTree></p:cSld>\
                \(map)<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
                """),
            ("ppt/slideMasters/_rels/slideMaster1.xml.rels", Self.relations([
                ("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml", false), ("rId2", "theme", "../theme/theme1.xml", false),
            ])),
            ("ppt/slideLayouts/slideLayout1.xml", Self.head + """
                <p:sldLayout \(Self.names)><p:cSld name="Blank"><p:spTree>\(Self.group)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
                """),
            ("ppt/slideLayouts/_rels/slideLayout1.xml.rels", Self.relations([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml", false)])),
            ("ppt/theme/theme1.xml", Self.head + """
                <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Made"><a:themeElements><a:clrScheme name="Made">\
                \(["dk1": "000000", "lt1": "FFFFFF", "dk2": "1F3864", "lt2": "E7E6E6", "hlink": "0563C1", "folHlink": "954F72"]
                    .merging((1...6).map { ("accent\($0)", "4472C4") }) { $1 }.map { #"<a:\#($0)><a:srgbClr val="\#($1)"/></a:\#($0)>"# }.joined())\
                </a:clrScheme><a:fontScheme name="Made"><a:majorFont><a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>\
                <a:minorFont><a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme><a:fmtScheme name="Made">\
                <a:fillStyleLst>\(fill)\(fill)\(fill)</a:fillStyleLst><a:lnStyleLst><a:ln>\(fill)</a:ln><a:ln>\(fill)</a:ln><a:ln>\(fill)</a:ln></a:lnStyleLst>\
                <a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>\
                <a:bgFillStyleLst>\(fill)\(fill)\(fill)</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>
                """),
            ("_rels/.rels", Self.relations([("rId1", "officeDocument", "ppt/presentation.xml", false)])),
            ("[Content_Types].xml", Self.head + """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
                <Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>\
                <Override PartName="/ppt/presentation.xml" ContentType="\(content("presentationml.presentation.main"))"/>\
                <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="\(content("presentationml.slideMaster"))"/>\
                <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="\(content("presentationml.slideLayout"))"/>\
                <Override PartName="/ppt/theme/theme1.xml" ContentType="\(content("theme"))"/>\(types)</Types>
                """),
        ]
        var files = written.map { (name: $0.0, data: Data($0.1.utf8)) }.filter { !missing.contains($0.name) && parts[$0.name] == nil }
        files += parts.sorted { $0.key < $1.key }.map { (name: $0.key, data: $0.value) }
        return files
    }

    var data: Data { ZipArchive.stored(files)! }
}

/// The parts of a deck of one slide that the app made, by name.
func parts(of drawing: [Data]) throws -> [String: String] {
    let zip = try ZipReader(drawing.reduce(Data(), +))
    return Dictionary(uniqueKeysWithValues: zip.entries.map { ($0.name, String(decoding: zip.packed($0) ?? Data(), as: UTF8.self)) })
}
