import Foundation
@testable import TNFormat

/// A Word document made here, as Word writes one and no larger than the system
/// needs to draw it. Nobody's words are in the repository. Both test bundles
/// build it.
struct WordFixture {
    /// The document's paragraphs and tables.
    var body: [String]
    /// The paper and the margins the last section has, with what else is said
    /// of it.
    var section = WordFixture.section()
    /// Headers, footers, notes and pictures, by the name the document uses: the
    /// last word of the type, the target, and whether it is outside.
    var relations: [(id: String, kind: String, target: String, isOutside: Bool)] = []
    /// More parts, by their paths. A `header` or another part of XML goes by
    /// what is inside it.
    var parts: [String: Data] = [:]
    /// What the document says every paragraph and run is unless told otherwise,
    /// here with no space after a paragraph.
    var defaults = "<w:pPrDefault/>"
    var fonts = "Arial"
    /// More styles than Normal.
    var styles = ""
    var numbering = ""
    var settings = ""
    /// What Word counted when it saved it.
    var pageCount: Int?
    var kind = "document.main"
    /// The document's own part, for what isn't one.
    var root = "w:document"
    /// Parts left out.
    var missing: Set<String> = []

    init(_ body: String...) { self.body = body }

    static let sentence = "Potatoes grow under the ground and are lifted in the autumn when the leaves have died back. "

    static func run(_ text: String, _ says: String = "") -> String {
        #"<w:r><w:rPr>\#(says)</w:rPr><w:t xml:space="preserve">\#(text)</w:t></w:r>"#
    }

    /// What is in it: runs, or words.
    static func paragraph(_ inside: String..., says: String = "") -> String {
        "<w:p><w:pPr>\(says)</w:pPr>" + inside.map { $0.hasPrefix("<") ? $0 : run($0) }.joined() + "</w:p>"
    }

    static let pageBreak = #"<w:r><w:br w:type="page"/></w:r>"#
    /// Where a page of Word's ended when it saved the file.
    static let savedBreak = "<w:r><w:lastRenderedPageBreak/></w:r>"
    static let tab = "<w:r><w:tab/></w:r>"

    static func field(_ code: String, _ shown: String) -> String {
        #"<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> \#(code) </w:instrText></w:r>"#
            + #"<w:r><w:fldChar w:fldCharType="separate"/></w:r>\#(run(shown))<w:r><w:fldChar w:fldCharType="end"/></w:r>"#
    }

    /// `more` comes first, where headers and what kind it is are said.
    static func section(_ more: String = "", width: Int = 612, height: Int = 792, margin: Int = 72, columns: Int = 1, after: String = "") -> String {
        """
        <w:sectPr>\(more)<w:pgSz w:w="\(width * 20)" w:h="\(height * 20)"/>\
        <w:pgMar w:top="\(margin * 20)" w:right="\(margin * 20)" w:bottom="\(margin * 20)" w:left="\(margin * 20)" w:header="720" w:footer="720" w:gutter="0"/>\
        <w:cols w:num="\(columns)" w:space="720"/>\(after)</w:sectPr>
        """
    }

    static func cell(_ inside: String..., width: Int = 100, says: String = "") -> String {
        #"<w:tc><w:tcPr><w:tcW w:w="\#(width * 20)" w:type="dxa"/>\#(says)</w:tcPr>"#
            + inside.map { $0.hasPrefix("<w:p") || $0.hasPrefix("<w:tbl") ? $0 : paragraph($0) }.joined() + "</w:tc>"
    }

    static func row(_ cells: String..., says: String = "") -> String { "<w:tr><w:trPr>\(says)</w:trPr>\(cells.joined())</w:tr>" }

    /// Every edge drawn, its columns `columns` wide.
    static func table(_ rows: [String], columns: [Int], says: String = "") -> String {
        let edges = ["top", "left", "bottom", "right", "insideH", "insideV"].map { #"<w:\#($0) w:val="single" w:sz="4" w:space="0" w:color="000000"/>"# }.joined()
        return #"<w:tbl><w:tblPr>\#(says)<w:tblW w:w="0" w:type="auto"/><w:tblBorders>\#(edges)</w:tblBorders></w:tblPr><w:tblGrid>"#
            + columns.map { #"<w:gridCol w:w="\#($0 * 20)"/>"# }.joined() + "</w:tblGrid>\(rows.joined())</w:tbl>"
    }

    private static func emu(_ points: Double) -> Int { Int(points * 12_700) }

    /// The picture the document calls `id`.
    static func picture(_ id: String, _ width: Double, _ height: Double, crop: String = "", turned: String = "") -> String {
        """
        <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="1" name="Picture"/><pic:cNvPicPr/></pic:nvPicPr>\
        <pic:blipFill><a:blip r:embed="\(id)"/>\(crop)<a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
        <pic:spPr><a:xfrm\(turned)><a:off x="0" y="0"/><a:ext cx="\(emu(width))" cy="\(emu(height))"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
        </pic:pic></a:graphicData></a:graphic>
        """
    }

    /// A box with words in it, of one color.
    static func shape(_ width: Double, _ height: Double, _ words: String, fill: String) -> String {
        """
        <a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp><wps:cNvSpPr txBox="1"/>\
        <wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(emu(width))" cy="\(emu(height))"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>\
        <a:solidFill><a:srgbClr val="\(fill)"/></a:solidFill></wps:spPr><wps:txbx><w:txbxContent>\(words)</w:txbxContent></wps:txbx><wps:bodyPr/></wps:wsp></a:graphicData></a:graphic>
        """
    }

    /// In a line, as a letter is.
    static func inline(_ graphic: String, _ width: Double, _ height: Double) -> String {
        """
        <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(emu(width))" cy="\(emu(height))"/><wp:docPr id="1" name="Picture"/>\(graphic)</wp:inline></w:drawing></w:r>
        """
    }

    /// Lying free, so far from where `across` and `down` say.
    static func anchored(
        _ graphic: String, _ width: Double, _ height: Double, x: Double, y: Double, across: String = "column", down: String = "paragraph",
        wrap: String = "None", isBehind: Bool = false, isShape: Bool = false
    ) -> String {
        let drawing = """
            <w:drawing><wp:anchor distT="0" distB="0" distL="114300" distR="114300" simplePos="0" relativeHeight="1" behindDoc="\(isBehind ? 1 : 0)" locked="0" layoutInCell="1" allowOverlap="1">\
            <wp:simplePos x="0" y="0"/><wp:positionH relativeFrom="\(across)"><wp:posOffset>\(emu(x))</wp:posOffset></wp:positionH>\
            <wp:positionV relativeFrom="\(down)"><wp:posOffset>\(emu(y))</wp:posOffset></wp:positionV><wp:extent cx="\(emu(width))" cy="\(emu(height))"/>\
            <wp:wrap\(wrap)\(wrap == "Square" ? #" wrapText="bothSides""# : "")/><wp:docPr id="2" name="Object"/><wp:cNvGraphicFramePr/>\(graphic)</wp:anchor></w:drawing>
            """
        return isShape ? #"<w:r><mc:AlternateContent><mc:Choice Requires="wps">\#(drawing)</mc:Choice></mc:AlternateContent></w:r>"# : "<w:r>\(drawing)</w:r>"
    }

    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let names = """
        xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="\(office)" xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math" \
        xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" \
        xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"
        """
    private static let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"

    /// `inside` as the part `element` is of: `w:hdr`, `w:ftr`, `w:footnotes`.
    static func part(_ element: String, _ inside: String) -> Data { Data("\(head)<\(element) \(names)>\(inside)</\(element)>".utf8) }

    var files: [(name: String, data: Data)] {
        func content(_ kind: String) -> String { "application/vnd.openxmlformats-officedocument.wordprocessingml.\(kind)+xml" }
        func relations(_ all: [(id: String, kind: String, target: String, isOutside: Bool)]) -> Data {
            Data((Self.head + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"# + all.map {
                #"<Relationship Id="\#($0.id)" Type="\#(Self.office)/\#($0.kind)" Target="\#($0.target)"\#($0.isOutside ? #" TargetMode="External""# : "")/>"#
            }.joined() + "</Relationships>").utf8)
        }
        let own = [("rId1", "styles", "styles.xml", false), ("rId2", "settings", "settings.xml", false), ("rId3", "numbering", "numbering.xml", false)]
        let types = (["document": kind, "styles": "styles", "settings": "settings", "numbering": "numbering"].map { ("word/\($0).xml", content($1)) }
            + self.relations.filter { ["header", "footer", "footnotes", "endnotes"].contains($0.kind) }.map { ("word/\($0.target)", content($0.kind)) })
            .map { #"<Override PartName="/\#($0)" ContentType="\#($1)"/>"# }.sorted().joined()
        let written: [String: Data] = [
            "word/document.xml": Self.part(root, "<w:body>\(body.joined())\(section)</w:body>"),
            "word/_rels/document.xml.rels": relations(own + self.relations),
            "word/styles.xml": Self.part("w:styles", """
                <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="\(fonts)" w:hAnsi="\(fonts)"/><w:sz w:val="22"/></w:rPr></w:rPrDefault>\(defaults)</w:docDefaults>\
                <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>\(styles)
                """),
            "word/settings.xml": Self.part("w:settings", settings), "word/numbering.xml": Self.part("w:numbering", numbering),
            "docProps/app.xml": Data("""
                \(Self.head)<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">\(pageCount.map { "<Pages>\($0)</Pages>" } ?? "")</Properties>
                """.utf8),
            "_rels/.rels": relations([("rId1", "officeDocument", "word/document.xml", false), ("rId2", "extended-properties", "docProps/app.xml", false)]),
            "[Content_Types].xml": Data((Self.head + """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
                <Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>\(types)</Types>
                """).utf8),
        ]
        return written.filter { !missing.contains($0.key) }.merging(parts) { $1 }.sorted { $0.key < $1.key }.map { (name: $0.key, data: $0.value) }
    }

    var data: Data { ZipArchive.stored(files)! }
}

/// The parts of a document as the system is handed it, by name.
func parts(of document: WordDocument) throws -> [String: String] { try parts(of: document.pieces) }
