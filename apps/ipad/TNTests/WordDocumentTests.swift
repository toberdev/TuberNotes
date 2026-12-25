import Foundation
import Testing
@testable import TNFormat
@testable import TNRender

@Suite("Word: the document as this app reads it")
struct WordDocumentTests {
    private typealias Word = WordFixture

    private func fault(_ data: Data) -> OfficeFault.Reason? {
        do throws(OfficeFault) {
            _ = try WordDocument(data)
            return nil
        } catch {
            #expect(error.program == .word)
            return error.reason
        }
    }

    private func mark(_ text: String) -> String { SlideMarkup.open + text + SlideMarkup.close }

    /// The document's own XML as the system is handed it.
    private func body(_ fixture: Word) throws -> String { try #require(try parts(of: WordDocument(fixture.data))["word/document.xml"]) }

    // MARK: What it says of its pages

    @Test("Its paper, margins and columns are each section's own, and a header it doesn't name is the last section's")
    func sections() throws {
        let one = Word.section(#"<w:headerReference w:type="default" r:id="h1"/><w:footerReference w:type="first" r:id="f1"/>"#, after: "<w:titlePg/>")
        var fixture = Word(Word.paragraph("one", says: one), Word.paragraph("two"))
        fixture.section = Word.section(#"<w:type w:val="continuous"/><w:headerReference w:type="even" r:id="h2"/>"#, width: 792, height: 612, margin: 36, columns: 2,
                                       after: #"<w:pgNumType w:fmt="lowerRoman" w:start="4"/>"#)
        fixture.relations = [("h1", "header", "header1.xml", false), ("h2", "header", "header2.xml", false), ("f1", "footer", "footer1.xml", false)]
        for (name, element) in [("header1", "w:hdr"), ("header2", "w:hdr"), ("footer1", "w:ftr")] {
            fixture.parts["word/\(name).xml"] = Word.part(element, Word.paragraph(name))
        }
        fixture.settings = #"<w:evenAndOddHeaders/><w:defaultTabStop w:val="480"/>"#
        fixture.pageCount = 7
        let document = try WordDocument(fixture.data), facts = document.facts
        #expect(facts.sections.count == 2 && facts.hasEvenPages && facts.tab == 24 && facts.pageCount == 7)
        let first = facts.sections[0], last = facts.sections[1]
        #expect([first.width, first.height, first.top, first.left] == [612, 792, 72, 72] && first.columns.isEmpty && first.hasFirst && !first.isContinuous)
        #expect([last.width, last.height, last.top, last.left] == [792, 612, 36, 36] && last.isContinuous && !last.hasFirst)
        #expect(last.columns == [[342, 36], [342, 0]] && last.numbers == "lowerRoman" && last.start == 4)
        #expect(first.heads == ["default": 0] && first.feet == ["first": 1])
        #expect(last.heads == ["default": 0, "even": 2] && last.feet == ["first": 1])
        #expect(facts.paragraphs.compactMap(\.ends) == [0])
        // Each is written into the document once, after what is its own.
        let xml = try body(fixture), places = [mark("h0"), "header1", mark("h1"), "footer1", mark("h2"), "header2"].map { xml.range(of: $0)?.lowerBound }
        #expect(places.compactMap(\.self).count == 6 && places.compactMap(\.self) == places.compactMap(\.self).sorted())
        #expect(!xml.contains("headerReference") && !xml.contains("footerReference"))
    }

    @Test("A page ends where the document says, and where Word had one end, and a page's number is asked for and not read")
    func breaks() throws {
        let xml = try body(Word(
            Word.paragraph("a", Word.pageBreak, "b"), Word.paragraph("c", Word.savedBreak, "d"), Word.paragraph(#"<w:r><w:br w:type="column"/></w:r>"#),
            Word.paragraph(#"<w:r><w:br/></w:r>"#), Word.paragraph("Page ", Word.field("PAGE", "3"), " of ", Word.field("NUMPAGES", "9")),
            Word.paragraph(#"<w:fldSimple w:instr=" PAGE ">\#(Word.run("3"))</w:fldSimple>"#), Word.paragraph(Word.field("DATE", "1 May"))
        ))
        #expect(xml.contains(mark("b")) && xml.contains(mark("l")) && xml.contains(mark("k")))
        #expect(!xml.contains("lastRenderedPageBreak") && !xml.contains(#"w:type="page""#) && xml.contains("<w:br/>"))
        #expect(xml.components(separatedBy: mark("i")).count == 3 && xml.contains(mark("j")) && !xml.contains(">9<") && !xml.contains(">3<"))
        #expect(xml.contains("1 May"), "a field that isn't a page's number keeps what it showed")
        let says = try WordDocument(Word(
            Word.paragraph("x", says: "<w:pageBreakBefore/><w:keepNext/>"), Word.paragraph("y", says: #"<w:pageBreakBefore w:val="0"/>"#)
        ).data).facts.paragraphs
        #expect(says[0].startsPage == true && says[0].staysWithNext == true && says[1].startsPage == nil)
    }

    @Test("No page ends in a header, a text box or a note, whatever is in one")
    func noBreaksInside() throws {
        let box = Word.anchored(Word.shape(90, 40, Word.paragraph("in", Word.pageBreak, Word.savedBreak, "side"), fill: "FFFF00"), 90, 40, x: 0, y: 0, isShape: true)
        var fixture = Word(Word.paragraph(box, #"<w:r><w:footnoteReference w:id="1"/></w:r>"#, "words"))
        fixture.section = Word.section(#"<w:headerReference w:type="default" r:id="h1"/>"#)
        fixture.relations = [("h1", "header", "header1.xml", false), ("n1", "footnotes", "footnotes.xml", false)]
        fixture.parts["word/header1.xml"] = Word.part("w:hdr", Word.paragraph("head", Word.pageBreak))
        fixture.parts["word/footnotes.xml"] = Word.part("w:footnotes", #"<w:footnote w:id="1">\#(Word.paragraph("a note", Word.pageBreak))</w:footnote>"#)
        let xml = try body(fixture)
        #expect(!xml.contains(mark("b")) && !xml.contains(mark("l")) && xml.contains("side") && xml.contains("a note"))
    }

    // MARK: What the system would leave out

    @Test("What the document says of every paragraph is written where the system reads it, and what one says of itself wins")
    func defaults() throws {
        var fixture = Word(Word.paragraph("x"))
        fixture.defaults = #"<w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="259" w:lineRule="auto"/></w:pPr></w:pPrDefault>"#
        fixture.fonts = "Calibri"
        fixture.styles = """
            <w:style w:type="paragraph" w:styleId="Own"><w:name w:val="Own"/><w:pPr><w:spacing w:after="0"/></w:pPr><w:rPr><w:sz w:val="30"/></w:rPr></w:style>\
            <w:style w:type="paragraph" w:styleId="Based"><w:name w:val="Based"/><w:basedOn w:val="Own"/></w:style>
            """
        let written = try #require(try parts(of: WordDocument(fixture.data))["word/styles.xml"]), styles = try #require(OfficeNode.read(Data(written.utf8)))
        func style(_ id: String) -> OfficeNode? { styles.all("w:style").first { $0.attributes["w:styleId"] == id } }
        let normal = style("Normal"), own = style("Own")
        #expect(normal?["w:pPr"]?["w:spacing"]?.attributes == ["w:after": "160", "w:line": "259", "w:lineRule": "auto"])
        #expect(normal?["w:rPr"]?["w:rFonts"]?.attributes["w:ascii"] == "Calibri" && normal?["w:rPr"]?["w:sz"]?.value == "22")
        #expect(own?["w:pPr"]?["w:spacing"]?.attributes == ["w:after": "0", "w:line": "259", "w:lineRule": "auto"] && own?["w:rPr"]?["w:sz"]?.value == "30")
        #expect(style("Based")?["w:pPr"] == nil, "it has them from the one it is based on")

        // A document that says nothing is in Word's own, and one without a
        // style of its own is given one.
        fixture.parts["word/styles.xml"] = Word.part("w:styles", "")
        let bare = try #require(try parts(of: WordDocument(fixture.data))["word/styles.xml"])
        #expect(bare.contains("Times New Roman") && bare.contains(#"w:default="1""#))
    }

    @Test("The space between lines is written as the one way the system reads, and a web page's between paragraphs as it is")
    func spacing() throws {
        let xml = try body(Word(
            Word.paragraph("exact", says: #"<w:spacing w:line="300" w:lineRule="exact"/>"#), Word.paragraph("least", says: #"<w:spacing w:line="500" w:lineRule="atLeast"/>"#),
            Word.paragraph("lines", says: #"<w:spacing w:line="480" w:lineRule="auto"/>"#), Word.paragraph("web", says: #"<w:spacing w:before="5" w:beforeAutospacing="1"/>"#)
        ))
        #expect(xml.contains(#"w:line="20300""#) && xml.contains(#"w:line="10500""#) && xml.contains(#"w:line="480""#) && xml.contains(#"w:before="280""#))
        #expect(!xml.contains("exact\"") && !xml.contains("atLeast") && !xml.contains("Autospacing"))
    }

    @Test("Tabs, borders, shades, highlights and tracked changes come out as Word shows them")
    func paragraphs() throws {
        var fixture = Word(
            Word.paragraph("x", says: #"<w:pStyle w:val="Head"/><w:tabs><w:tab w:val="clear" w:pos="4680"/><w:tab w:val="end" w:leader="dot" w:pos="9360"/></w:tabs>"#),
            Word.paragraph("y", says: #"<w:pBdr><w:top w:val="double" w:sz="8" w:space="1" w:color="FF0000"/><w:left w:val="nil"/></w:pBdr><w:shd w:val="clear" w:fill="D9E2F3"/>"#),
            Word.paragraph(Word.run("lit", #"<w:highlight w:val="yellow"/>"#), #"<w:ins w:id="1">\#(Word.run("added"))</w:ins>"#,
                           #"<w:del w:id="2"><w:r><w:delText>removed</w:delText></w:r></w:del>"#, #"<w:moveFrom w:id="3">\#(Word.run("before"))</w:moveFrom>"#,
                           #"<w:moveTo w:id="4">\#(Word.run("moved"))</w:moveTo>"#, "<w:r><w:noBreakHyphen/><w:softHyphen/></w:r>")
        )
        fixture.styles = #"<w:style w:type="paragraph" w:styleId="Head"><w:name w:val="Head"/><w:pPr><w:tabs><w:tab w:val="center" w:pos="4680"/><w:tab w:val="left" w:pos="720"/></w:tabs></w:pPr></w:style>"#
        let facts = try WordDocument(fixture.data).facts.paragraphs, xml = try body(fixture)
        #expect(facts[0].tabs == [.init(at: 36, kind: "left", leader: nil), .init(at: 468, kind: "right", leader: "dot")])
        #expect(facts[1].shade == "#D9E2F3" && facts[1].edges == ["top": .init(width: 1.5, color: "#FF0000", style: "double", gap: 1)])
        #expect(xml.contains(#"w:fill="FFFF00""#) && xml.contains("added") && xml.contains("moved") && xml.contains("\u{2011}") && xml.contains("\u{AD}"))
        #expect(!xml.contains("removed") && !xml.contains("before<") && !xml.contains("w:moveTo") && !xml.contains("pBdr"))
    }

    @Test("Signs in the fonts Word keeps signs in are the signs, and a letter with no plain sign is left as it is")
    func signs() throws {
        let xml = try body(Word(
            Word.paragraph(#"<w:r><w:sym w:font="Wingdings" w:char="F0FC"/><w:sym w:font="Symbol" w:char="F061"/><w:sym w:font="Potato" w:char="F061"/></w:r>"#),
            Word.paragraph(Word.run("\u{F0B7}b", #"<w:rFonts w:ascii="Symbol" w:hAnsi="Symbol"/>"#))
        ))
        #expect(xml.contains("✓") && xml.contains("α") && xml.contains(#"w:font="Potato""#) && xml.contains("•β"))
        #expect(WordSigns.sign("\u{F0E0}", in: "WINGDINGS") == "→" && WordSigns.sign("a", in: "Arial") == nil && WordSigns.sign("\u{FFFF}", in: "Symbol") == nil)
    }

    @Test("A table keeps its columns, its head, the cells that go down and what its style says of it")
    func tables() throws {
        let rows = [
            Word.row(Word.cell("a"), Word.cell("b"), says: "<w:tblHeader/>"),
            Word.row(Word.cell("c", says: #"<w:vMerge w:val="restart"/>"#), Word.cell("d"), says: "<w:cantSplit/>"),
            Word.row(Word.cell("", says: "<w:vMerge/>"), Word.cell("e", says: #"<w:tcMar><w:left w:w="200" w:type="dxa"/></w:tcMar>"#), says: #"<w:trHeight w:val="600" w:hRule="exact"/>"#),
        ]
        var fixture = Word(Word.table(rows, columns: [100, 150], says: #"<w:tblStyle w:val="Grid"/><w:jc w:val="center"/>"#), Word.paragraph("after"))
        fixture.styles = """
            <w:style w:type="table" w:styleId="Grid"><w:name w:val="Grid"/><w:pPr><w:jc w:val="right"/></w:pPr><w:tblPr><w:tblCellMar><w:left w:w="100" w:type="dxa"/></w:tblCellMar></w:tblPr>\
            <w:tblStylePr w:type="firstRow"><w:rPr><w:b/></w:rPr><w:tcPr><w:shd w:val="clear" w:fill="112233"/></w:tcPr></w:tblStylePr></w:style>
            """
        let facts = try WordDocument(fixture.data).facts, table = try #require(facts.tables.first), xml = try body(fixture)
        #expect(facts.tables.count == 1 && table.columns == [100, 150] && table.heads == 1 && table.whole == [1] && table.align == "center")
        #expect(table.spans == [[1, 0, 2]] && table.fixed == [[2, 30]] && table.padding[3] == 5)
        #expect(table.paddings.map { $0[0...1] } == [[2, 1]] && table.paddings.first?.last == 10)
        #expect(xml.components(separatedBy: "112233").count == 3, "the first row's two cells")
        #expect(xml.components(separatedBy: "<w:b/>").count == 3 && xml.components(separatedBy: #"<w:jc w:val="right"/>"#).count == 7)
    }

    @Test("Notes are numbered in their order, each written once, and one the person gave a sign of their own keeps it")
    func notes() throws {
        func reference(_ kind: String, _ id: Int, _ says: String = "") -> String { #"<w:r><w:\#(kind)Reference w:id="\#(id)"\#(says)/></w:r>"# }
        var fixture = Word(
            Word.paragraph("a", reference("footnote", 5), "b", reference("footnote", 2)), Word.paragraph("c", reference("endnote", 1), reference("endnote", 3)),
            Word.paragraph(#"<w:r><w:footnoteReference w:id="7" w:customMarkFollows="1"/><w:t>*</w:t></w:r>"#)
        )
        fixture.relations = [("n1", "footnotes", "footnotes.xml", false), ("n2", "endnotes", "endnotes.xml", false)]
        for kind in ["footnote", "endnote"] {
            fixture.parts["word/\(kind)s.xml"] = Word.part("w:\(kind)s", [5, 2, 1, 3, 7].map {
                #"<w:\#(kind) w:id="\#($0)">\#(Word.paragraph("<w:r><w:\(kind)Ref/></w:r>", " \(kind) \($0)"))</w:\#(kind)>"#
            }.joined())
        }
        let document = try WordDocument(fixture.data), xml = try body(fixture)
        #expect(document.facts.notes.count == 3)
        for (first, second) in [("footnote 5", "footnote 2"), ("endnote 1", "endnote 3")] {
            #expect(try #require(xml.range(of: first)).lowerBound < #require(xml.range(of: second)).lowerBound)
        }
        #expect(xml.contains(">1</w:t><w:t>\(mark("n0"))") && xml.contains(">2</w:t><w:t>\(mark("n1"))") && xml.contains(">i</w:t>") && xml.contains(">ii</w:t>"))
        #expect(xml.contains("\(mark("n2"))</w:t><w:t>*") && !xml.contains(">3</w:t>") && xml.components(separatedBy: mark("e")).count == 2)
    }

    @Test("What lies free of the text says where from and how the words go round it, and what is turned or cut is told apart from what isn't")
    func objects() throws {
        var fixture = Word(
            Word.paragraph(Word.anchored(Word.picture("p1", 100, 50, crop: #"<a:srcRect l="25000" b="10000"/>"#, turned: #" rot="5400000" flipH="1""#), 100, 50, x: 30, y: -12, across: "page", down: "margin", wrap: "Square", isBehind: true)),
            Word.paragraph(Word.inline(Word.picture("p1", 100, 50), 100, 50)), Word.paragraph(Word.inline(Word.picture("p1", 100, 50, turned: #" rot="5400000""#), 100, 50))
        )
        fixture.relations = [("p1", "image", "media/a.png", false)]
        fixture.parts["word/media/a.png"] = Data("a picture".utf8)
        let document = try WordDocument(fixture.data), first = document.facts.objects[0]
        #expect(document.facts.objects.count == 2, "one in a line that is as it was made is right already")
        #expect([first.width, first.height, first.x, first.y, first.turn] == [100, 50, 30, -12, 90] && first.across == "page" && first.down == "margin")
        #expect(first.wrap == "around" && first.isBehind && first.flip == 1 && first.crop == [0, 0, 0.1, 0.25] && first.gap == [0, 9, 0, 9])
        #expect(document.facts.objects[1].isInline && document.facts.objects[1].turn == 90)
        #expect(try parts(of: document)["word/media/a.png"] == "a picture")
    }

    // MARK: Formulas

    @Test("Every kind of formula is one the app can set", arguments: [
        ("<m:f><m:num>\(math("a+b"))</m:num><m:den>\(math("2"))</m:den></m:f>", "\\frac{a+b}{2}"),
        ("<m:sSup><m:e>\(math("c"))</m:e><m:sup>\(math("2"))</m:sup></m:sSup>", "{c}^{2}"),
        ("<m:sSubSup><m:e>\(math("x"))</m:e><m:sub>\(math("i"))</m:sub><m:sup>\(math("2"))</m:sup></m:sSubSup>", "{x}_{i}^{2}"),
        ("<m:rad><m:radPr><m:degHide m:val=\"1\"/></m:radPr><m:deg/><m:e>\(math("x"))</m:e></m:rad>", "\\sqrt{x}"),
        ("<m:rad><m:deg>\(math("3"))</m:deg><m:e>\(math("x"))</m:e></m:rad>", "\\sqrt[{3}]{x}"),
        ("<m:nary><m:naryPr><m:chr m:val=\"∑\"/></m:naryPr><m:sub>\(math("i=1"))</m:sub><m:sup>\(math("n"))</m:sup><m:e>\(math("i"))</m:e></m:nary>", "∑_{i=1}^{n} {i}"),
        ("<m:d><m:dPr><m:begChr m:val=\"[\"/><m:endChr m:val=\"]\"/></m:dPr><m:e>\(math("x"))</m:e></m:d>", "\\left[x\\right]"),
        ("<m:func><m:fName>\(math("sin", "p"))</m:fName><m:e>\(math("x"))</m:e></m:func>", "\\sin  {x}"),
        ("<m:acc><m:accPr><m:chr m:val=\"\u{20D7}\"/></m:accPr><m:e>\(math("v"))</m:e></m:acc>", "\\vec{v}"),
        ("<m:m><m:mr><m:e>\(math("a"))</m:e><m:e>\(math("b"))</m:e></m:mr><m:mr><m:e>\(math("c"))</m:e><m:e>\(math("d"))</m:e></m:mr></m:m>", "\\begin{matrix}a & b\\\\c & d\\end{matrix}"),
        ("<m:eqArr><m:e>\(math("x&amp;=1"))</m:e><m:e>\(math("y&amp;=2"))</m:e></m:eqArr>", "\\begin{aligned}x&=1\\\\y&=2\\end{aligned}"),
        ("<m:limLow><m:e>\(math("lim", "p"))</m:e><m:lim>\(math("x→0"))</m:lim></m:limLow>", "\\lim _{x→0}"),
        ("<m:r><m:rPr><m:nor/></m:rPr><m:t>if {x}</m:t></m:r>", "\\text{if x}"), (math("{a_1} 50%"), "\\{a\\_1\\}\\ 50\\%"),
    ])
    func formulas(_ written: String, _ latex: String) throws {
        let document = try WordDocument(Word(Word.paragraph("so ", "<m:oMath>\(written)</m:oMath>"), Word.paragraph("<m:oMathPara><m:oMath>\(written)</m:oMath></m:oMathPara>")).data)
        #expect(document.formulas.map(\.latex) == [latex, latex] && document.formulas.map(\.isInline) == [true, false])
        let markup = try MathMarkup(latex), line = try #require(MathSetting(markup, isInline: true)), own = try #require(MathSetting(markup))
        #expect(line.size.width > 0 && line.size.height <= own.size.height + 0.001 && !line.outline.isEmpty)
    }

    private static func math(_ words: String, _ style: String = "i") -> String { #"<m:r><m:rPr><m:sty m:val="\#(style)"/></m:rPr><m:t>\#(words)</m:t></m:r>"# }

    // MARK: What the system is handed

    @Test("The system is handed the document and what draws it, without its comments, its fonts and its macros")
    func handed() throws {
        var fixture = Word(Word.paragraph(#"<w:commentRangeStart w:id="0"/>"#, "remarked", #"<w:commentRangeEnd w:id="0"/><w:r><w:commentReference w:id="0"/></w:r>"#))
        fixture.relations = [
            ("c1", "comments", "comments.xml", false), ("c2", "vbaProject", "vbaProject.bin", false), ("c3", "image", "media/a.png", false), ("c4", "attachedTemplate", "https://example.com/a.dotm", true),
        ]
        fixture.parts = ["word/comments.xml": Data("<w:comments/>".utf8), "word/vbaProject.bin": Data("macros".utf8), "word/media/a.png": Data("a".utf8)]
        for kind in ["document.main", "template.main"] {
            fixture.kind = kind
            let document = try WordDocument(fixture.data), names = Set(try parts(of: document).keys)
            #expect(names == [
                "[Content_Types].xml", "_rels/.rels", "word/_rels/document.xml.rels", "word/document.xml", "word/media/a.png", "word/numbering.xml", "word/settings.xml", "word/styles.xml",
            ])
            #expect(document.mimeType == "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
        }
        #expect(try !body(fixture).contains("comment"))
    }

    @Test("What only calls itself a document is refused, by what is wrong with it")
    func refusals() throws {
        let plain = Word(Word.paragraph("one"))
        #expect(fault(plain.data) == nil)
        #expect(fault(Data()) == .notOne)
        #expect(fault(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 400)) == .notOne, "a picture")
        #expect(fault(try #require(ZipArchive.stored([(name: "a.txt", data: Data("a".utf8))]))) == .notOne, "another zip")
        #expect(fault(DeckFixture(DeckFixture.Slide()).data) == .notOne, "a deck")
        #expect(fault(plain.data.dropLast(40)) == .damaged, "cut short")
        for empty in [Word(), Word(Word.paragraph("")), Word(Word.paragraph(" "), Word.paragraph(Word.pageBreak))] { #expect(fault(empty.data) == .empty) }
        for (name, xml) in [("word/document.xml", "<w:document"), ("word/styles.xml", "<w:styles>"), ("word/document.xml", "<w:document/>")] {
            var broken = plain
            broken.parts[name] = Data(xml.utf8)
            #expect(fault(broken.data) == .damaged, "\(name) \(xml)")
        }
        var deep = plain
        deep.parts["word/document.xml"] = Word.part("w:document", String(repeating: "<w:tbl>", count: 5000) + String(repeating: "</w:tbl>", count: 5000))
        #expect(fault(deep.data) == .damaged, "a table in a table five thousand times")
        // Without the parts most have, it is still a document.
        var bare = plain
        bare.missing = ["word/styles.xml", "word/settings.xml", "word/numbering.xml", "docProps/app.xml"]
        #expect(fault(bare.data) == nil)
    }

    @Test("A document of the old kind and rich text are taken as they are, but for one with a password")
    func oldDocuments() throws {
        func old(_ name: String, flags: UInt8 = 0) -> Data {
            Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 504) + Data([0xEC, 0xA5]) + Data(count: 9) + Data([flags]) + Data(count: 500)
                + name.data(using: .utf16LittleEndian)! + Data(count: 64)
        }
        #expect(fault(old("EncryptedPackage")) == .locked && fault(old("WordDocument", flags: 0x01)) == .locked && fault(old("PowerPoint Document")) == .notOne)
        let data = old("WordDocument"), document = try WordDocument(data)
        #expect(document.pieces == [data] && document.mimeType == "application/msword" && document.facts.sections.isEmpty)

        let rich = Data(#"{\rtf1\ansi\paperw11906\paperh16838\margl1440\margt720 one\page two\pard\pagebb three\\page\par\pagebb0 four\sect\sectd\sbknone five\sect\sectd six\par}"#.utf8), text = try WordDocument(rich)
        let page = try #require(text.facts.sections.first)
        #expect([page.width, page.height, page.left, page.top] == [595.3, 841.9, 72, 36] && text.mimeType == "application/rtf")
        let written = String(decoding: text.pieces.reduce(Data(), +), as: UTF8.self)
        // A break, a paragraph that begins a page and a section that does, and
        // neither what is written like one nor what says it doesn't.
        let mark = #"{\uc0\u-6720 b\u-6719 }"#
        #expect(written.hasSuffix("one\(mark)two\\pard\(mark)three\\\\page\\par\\pagebb0 four\\sect\\sectd\\sbknone five\(mark)\\sectd six\\par{\\fs200\\uc0\\u-6720 s\\u-6719 }}"), "\(written)")
    }

    @Test("A document that would unpack to more than it may is refused before anything is unpacked")
    func bombs() throws {
        func bomb(_ name: String, says size: Int, count: Int = 1) throws -> Data {
            var entries = Word(Word.paragraph("one")).files.map {
                ZipArchive.Packed(name: $0.name, method: 0, checksum: ZipArchive.checksum($0.data), bytes: $0.data, size: $0.data.count)
            }
            entries.removeAll { $0.name == name }
            for index in 0..<count { entries.append(.init(name: count == 1 ? name : "\(name)\(index)", method: 8, checksum: 0, bytes: Data([3, 0]), size: size)) }
            return try #require(ZipArchive.pieces(entries, modified: Date())).reduce(Data(), +)
        }
        #expect(fault(try bomb("word/media/a", says: 1 << 30, count: 3)) == .tooBig)
        #expect(fault(try bomb("word/document.xml", says: 100 << 20)) == .tooBig)
        #expect(fault(try bomb("word/document.xml", says: 1000)) == .damaged)
    }

    // MARK: Whatever is in it

    @Test("XML is written as it was read, whatever its words")
    func nodes() throws {
        var random = SeededRandom(seed: 11)
        func made(_ depth: Int) -> OfficeNode {
            let words = ["a", " & ", "<b>", "\"quoted\"", "\n\t", "é😀", "]]>", "\u{E5C0}b\u{E5C1}"]
            let node = OfficeNode("w:n\(Int.random(in: 0..<9, using: &random))")
            for _ in 0..<Int.random(in: 0..<3, using: &random) { node.attributes["w:a\(Int.random(in: 0..<5, using: &random))"] = words.randomElement(using: &random) }
            for _ in 0..<(depth > 5 ? 0 : Int.random(in: 0..<5, using: &random)) {
                // Two runs of words beside each other are read as one.
                if Bool.random(using: &random), node.children.last?.name != "" { node.children.append(OfficeNode(words: words.randomElement(using: &random)!)) } else { node.children.append(made(depth + 1)) }
            }
            return node
        }
        for _ in 0..<200 {
            let node = made(0), xml = node.xml
            #expect(OfficeNode.read(xml)?.xml == xml && OfficeNode.read(xml)?.text == node.text)
            #expect(node.copy.xml == xml)
        }
    }

    /// Its parts put together any way at all, and then its bytes: it is read
    /// or refused, and what is read is XML with every fact there that a mark
    /// asks for.
    @Test("A document put together at random is read or refused, and never anything else")
    func anything() throws {
        var random = SeededRandom(seed: 5)
        let bits = [
            Word.run("words"), Word.pageBreak, Word.savedBreak, Word.tab, Word.field("PAGE", "1"), #"<w:r><w:fldChar w:fldCharType="end"/></w:r>"#, #"<w:r><w:fldChar w:fldCharType="begin"/></w:r>"#,
            "<m:oMath>\(Self.math("x"))</m:oMath>", "<m:oMathPara><m:oMath/></m:oMathPara>", #"<w:r><w:footnoteReference w:id="1"/></w:r>"#, #"<w:r><w:endnoteReference w:id="9"/></w:r>"#,
            Word.inline(Word.picture("p1", 10, 10, turned: #" rot="60000""#), 10, 10), Word.anchored(Word.shape(10, 10, Word.paragraph("in", Word.pageBreak), fill: "000000"), 10, 10, x: 0, y: 0, isShape: true),
            "<w:r><mc:AlternateContent/></w:r>", "<w:r><w:drawing/></w:r>", #"<w:hyperlink r:id="none">"# + Word.run("link") + "</w:hyperlink>", "<w:sdt><w:sdtContent/></w:sdt>",
            "<w:r><w:ruby><w:rt>\(Word.run("small"))</w:rt><w:rubyBase>\(Word.run("big"))</w:rubyBase></w:ruby></w:r>", "<w:r><w:ruby/></w:r>", #"<w:r><w:sym w:char="ZZ"/></w:r>"#,
        ]
        let says = [
            "", #"<w:pStyle w:val="Loop"/>"#, #"<w:tabs><w:tab/></w:tabs>"#, #"<w:spacing w:line="-99999" w:lineRule="exact"/>"#, #"<w:spacing w:line="nan" w:lineRule="atLeast"/>"#, #"<w:sectPr><w:pgSz w:w="inf" w:h="-9"/><w:cols w:num="1e300"/><w:pgNumType w:start="nan"/></w:sectPr>"#, "<w:pBdr><w:top/></w:pBdr>",
            Word.section(columns: 90), #"<w:sectPr><w:cols w:num="-4"/></w:sectPr>"#, "<w:sectPr/>",
        ]
        func paragraph() -> String { Word.paragraph((0..<Int.random(in: 0..<4, using: &random)).map { _ in bits.randomElement(using: &random)! }.joined(), says: says.randomElement(using: &random)!) }
        func block(_ depth: Int) -> String {
            guard depth < 3, Int.random(in: 0..<4, using: &random) == 0 else { return paragraph() }
            let merges = ["", "<w:vMerge/>", #"<w:vMerge w:val="restart"/>"#, #"<w:gridSpan w:val="0"/>"#, #"<w:gridSpan w:val="900"/>"#]
            let rows = (0..<Int.random(in: 0..<4, using: &random)).map { _ in
                "<w:tr>" + (0..<Int.random(in: 0..<4, using: &random)).map { _ in "<w:tc><w:tcPr>\(merges.randomElement(using: &random)!)</w:tcPr>\(block(depth + 1))</w:tc>" }.joined() + "</w:tr>"
            }
            return Word.table(rows, columns: [10, 20], says: #"<w:tblStyle w:val="Loop"/>"#)
        }
        var read = 0
        for _ in 0..<150 {
            var fixture = Word()
            fixture.body = (0..<8).map { _ in block(0) }
            // Two styles, each based on the other.
            fixture.styles = ["paragraph", "table"].map { #"<w:style w:type="\#($0)" w:styleId="Loop"><w:basedOn w:val="Loop"/></w:style>"# }.joined()
            fixture.relations = [("p1", "image", "media/none.png", false), ("n1", "footnotes", "footnotes.xml", false)]
            // A note that has a note, itself.
            fixture.parts["word/footnotes.xml"] = Word.part("w:footnotes", #"<w:footnote w:id="1">\#(Word.paragraph("note", #"<w:r><w:footnoteReference w:id="1"/></w:r>"#))</w:footnote>"#)
            var data = fixture.data
            if let document = try? WordDocument(data) {
                read += 1
                let xml = try #require(try parts(of: document)["word/document.xml"]), facts = document.facts
                #expect(OfficeNode.read(Data(xml.utf8)) != nil)
                for match in xml.matches(of: /\u{E5C0}([a-z])(\d+)\u{E5C1}/) {
                    let count = ["p": facts.paragraphs.count, "t": facts.tables.count, "o": facts.objects.count, "m": document.formulas.count, "n": facts.notes.count][String(match.1)]
                    #expect(count.map { Int(match.2)! < $0 } ?? true, "\(match.0)")
                }
                #expect(facts.sections.allSatisfy { $0.columns.count <= 12 && $0.columns.allSatisfy { $0[0] > 0 } })
                #expect(throws: Never.self) { try JSONEncoder().encode(facts) }
            }
            for _ in 0..<3 {
                data[Int.random(in: 0..<data.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
                _ = fault(data)
            }
        }
        #expect(read > 100)
    }
}
