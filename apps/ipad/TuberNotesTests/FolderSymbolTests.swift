import Testing
@testable import TNLibrary
@testable import TNModel
@testable import TuberNotes

@Suite("Folder symbols")
struct FolderSymbolTests {
    /// Every name a folder's record has ever been given. Add to it; take
    /// nothing out and change nothing in it, or a folder somewhere loses its
    /// symbol (`Docs/Contract.md`, *A folder's symbol is a name*).
    private static let shipped = """
        folder.fill star.fill heart.fill bookmark smile flag pin tag lightBulb calendar clock bell lock archiveBox
        trophy gift graduationcap.fill book.closed.fill openBook books pencil checklist backpack apple
        calculator summation pi integral squareRoot infinity percent graph rightTriangle drawingCompass
        protractor matrix dice flask beaker testTube molecule benzene element drop flame cell dna bacterium
        virus leaf microscope neuron fish pulse stethoscope pill syringe brain tooth bone eye atom magnet
        newtonsCradle wave prism thermometer planet telescope rocket gear wrench hardHat ruler bridge crane
        windTurbine cube chip resistor capacitor inductor diode transistor andGate opAmp battery plug
        lightning code braces terminal laptop binaryTree branch database bug robot translate speech globe
        map scroll museum quill gavel scales palette paintbrush theaterMasks music microphone camera film
        briefcase.fill barChart pieChart money megaphone home people airplane car food coffee shopping ball
        dumbbell gameController paw tree mountain sun cloud
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    @Test("Every symbol keeps the name it shipped under, and each is itself alone")
    func namesStand() {
        let looks = FolderSymbols.subjects.flatMap(\.looks)
        #expect(looks.map(\.symbol.rawValue) == Self.shipped)
        #expect(Set(looks.map(\.symbol)).count == looks.count)
        #expect(Set(looks.map(\.icon)).count == looks.count)
        #expect(Set(looks.map(\.name)).count == looks.count)
    }

    @Test("A symbol this build does not draw is drawn as a folder")
    func theUnknown() {
        let newer = FolderSymbol(rawValue: "a symbol from a newer build")
        #expect(FolderSymbols.look(of: newer) == nil)
        #expect(newer.icon == .folder)
        #expect(FolderSymbol.school.icon == .school)
    }

    @Test("A symbol is found by its name, by a related word and by its subject", arguments: [
        ("flask", "Flask"), ("reaction", "Flask"), ("chem", "Flask"), ("ochem", "Benzene ring"),
        ("EE", "Resistor"), ("circuit", "Resistor"), ("Circuits", "Resistor"), ("reactions", "Beaker"), ("op amp", "Op amp"), ("logic", "AND gate"),
        ("calc", "Integral"), ("linear algebra", "Matrix"), ("cs", "Binary tree"), ("3d", "Cube"),
        ("newtons cradle", "Newton\u{2019}s cradle"), ("Caf\u{e9}", "Coffee"),
    ])
    func finding(query: String, name: String) {
        #expect(FolderSymbols.found(for: query).map(\.name).contains(name), "\(query)")
    }

    @Test("What is named for the words comes before what is only about them, and nonsense finds nothing")
    func theOrder() {
        #expect(FolderSymbols.found(for: "atom").map(\.name).first == "Atom")
        #expect(FolderSymbols.found(for: "graph").map(\.name).first == "Graph")
        #expect(FolderSymbols.found(for: "zzz").isEmpty)
        #expect(FolderSymbols.found(for: "flask piano").isEmpty, "every word has to be meant")
    }

    @Test("A folder's own name suggests its symbols, and one that says nothing suggests none", arguments: [
        ("Organic Chemistry II", "Benzene ring"), ("General Chemistry", "Flask"), ("Bio 220", "Cell"), ("CS101", "Code"),
        ("Linear Algebra", "Matrix"), ("Computers", "Chip"), ("Sub central", nil), ("My folder", nil), ("2027", nil), ("", nil),
    ] as [(String, String?)])
    func suggesting(folder: String, first: String?) {
        #expect(FolderSymbols.suggested(for: folder).first?.name == first, "\(folder)")
    }
}
