import Foundation
import TNLibrary
import TNModel

/// One symbol a folder can be given: the name its record keeps, the icon
/// drawn for it, what it is called, and the words that find it.
struct FolderSymbolLook: Identifiable {
    let symbol: FolderSymbol
    let icon: Icon
    let name: String
    let words: String

    var id: FolderSymbol { symbol }

    /// `kept` is written to disk and synced, so once it has shipped it never
    /// changes, whatever becomes of the icon or the words.
    init(_ kept: String, _ icon: Icon, _ name: String, _ words: String) {
        self.symbol = FolderSymbol(rawValue: kept)
        self.icon = icon
        self.name = name
        self.words = words
    }
}

/// Every symbol the app draws for a folder, by subject, and how one is
/// found: by its own name, by a related word, or by its subject.
enum FolderSymbols {
    struct Subject: Identifiable {
        let title: String
        /// What else the subject is called: a search for it, or a folder
        /// named for it, brings all of it. Empty for one that is no subject,
        /// as in a General Chemistry.
        let words: String
        let looks: [FolderSymbolLook]

        var id: String { title }

        init(_ title: String, _ words: String, _ looks: [FolderSymbolLook]) {
            self.title = title
            self.words = words
            self.looks = looks
        }
    }

    static let subjects: [Subject] = [
        Subject("General", "", [
            FolderSymbolLook("folder.fill", .folder, "Folder", "plain default none"),
            FolderSymbolLook("star.fill", .favorite, "Star", "favorite best important"),
            FolderSymbolLook("heart.fill", .heart, "Heart", "love personal favorite health wellness"),
            FolderSymbolLook("bookmark", .bookmark, "Bookmark", "saved later reading"),
            FolderSymbolLook("smile", .smile, "Smile", "happy fun personal face friends"),
            FolderSymbolLook("flag", .flag, "Flag", "important goal priority country"),
            FolderSymbolLook("pin", .pin, "Pin", "important keep pushpin"),
            FolderSymbolLook("tag", .tag, "Tag", "label price sale"),
            FolderSymbolLook("lightBulb", .explain, "Light bulb", "idea lightbulb brainstorm inspiration philosophy"),
            FolderSymbolLook("calendar", .calendar, "Calendar", "schedule planner planning semester term date meeting agenda"),
            FolderSymbolLook("clock", .clock, "Clock", "time deadline hours due"),
            FolderSymbolLook("bell", .bell, "Bell", "reminder alarm notification"),
            FolderSymbolLook("lock", .lock, "Lock", "private secret password security cybersecurity cryptography"),
            FolderSymbolLook("archiveBox", .archive, "Archive box", "old storage past finished done"),
            FolderSymbolLook("trophy", .trophy, "Trophy", "award prize win competition contest achievement"),
            FolderSymbolLook("gift", .gift, "Gift", "present birthday holiday party christmas"),
        ]),
        Subject("School", "class classes homework study studying college university student", [
            FolderSymbolLook("graduationcap.fill", .school, "Graduation cap", "school education degree graduate thesis"),
            FolderSymbolLook("book.closed.fill", .notebook, "Notebook", "book journal diary"),
            FolderSymbolLook("openBook", .read, "Open book", "reading literature english textbook novel"),
            FolderSymbolLook("books", .shelf, "Books", "library shelf literature reading"),
            FolderSymbolLook("pencil", .rename, "Pencil", "writing essay draft sketch assignment"),
            FolderSymbolLook("checklist", .checklist, "Checklist", "todo tasks list exam test quiz plan"),
            FolderSymbolLook("backpack", .backpack, "Backpack", "bag kindergarten camping"),
            FolderSymbolLook("apple", .apple, "Apple", "teacher teaching fruit nutrition diet"),
        ]),
        Subject("Math", "maths mathematics", [
            FolderSymbolLook("calculator", .calculator, "Calculator", "calculate arithmetic numbers accounting"),
            FolderSymbolLook("summation", .sum, "Summation", "sigma sum series statistics discrete"),
            FolderSymbolLook("pi", .pi, "Pi", "circle trigonometry constant precalculus"),
            FolderSymbolLook("integral", .integral, "Integral", "calculus integration analysis differential equations"),
            FolderSymbolLook("squareRoot", .root, "Square root", "radical algebra prealgebra"),
            FolderSymbolLook("infinity", .infinity, "Infinity", "limit limits calculus endless"),
            FolderSymbolLook("percent", .percent, "Percent", "ratio interest discount statistics"),
            FolderSymbolLook("graph", .graph, "Graph", "function plot curve algebra precalculus"),
            FolderSymbolLook("rightTriangle", .rightTriangle, "Right triangle", "geometry trigonometry pythagoras angle"),
            FolderSymbolLook("drawingCompass", .compass, "Compass", "geometry construction drafting architecture"),
            FolderSymbolLook("protractor", .protractor, "Protractor", "geometry angle degrees"),
            FolderSymbolLook("matrix", .matrix, "Matrix", "linear algebra vector array"),
            FolderSymbolLook("dice", .dice, "Dice", "probability statistics stats random chance game"),
        ]),
        Subject("Chemistry", "chemical chemist lab science", [
            FolderSymbolLook("flask", .flask, "Flask", "reaction experiment erlenmeyer solution"),
            FolderSymbolLook("beaker", .beaker, "Beaker", "experiment reaction solution measure"),
            FolderSymbolLook("testTube", .testTube, "Test tube", "experiment reaction sample biochemistry"),
            FolderSymbolLook("molecule", .molecule, "Molecule", "compound bond reaction atom structure biochemistry"),
            FolderSymbolLook("benzene", .benzene, "Benzene ring", "organic ochem orgo aromatic hexagon"),
            FolderSymbolLook("element", .element, "Element", "periodic table sodium atom inorganic"),
            FolderSymbolLook("drop", .drop, "Drop", "water liquid fluid acid blood oil"),
            FolderSymbolLook("flame", .flame, "Flame", "fire burn heat reaction combustion thermodynamics thermo"),
        ]),
        Subject("Biology", "biological bio life science", [
            FolderSymbolLook("cell", .cell, "Cell", "nucleus cytology membrane"),
            FolderSymbolLook("dna", .dna, "DNA", "genetics gene genome helix heredity"),
            FolderSymbolLook("bacterium", .bacterium, "Bacterium", "bacteria microbiology microbe germ"),
            FolderSymbolLook("virus", .virus, "Virus", "infection immunology epidemiology germ disease"),
            FolderSymbolLook("leaf", .leaf, "Leaf", "plant botany nature environment ecology sustainability"),
            FolderSymbolLook("microscope", .microscope, "Microscope", "histology lab research"),
            FolderSymbolLook("neuron", .neuron, "Neuron", "nerve neuroscience neurology synapse"),
            FolderSymbolLook("fish", .fish, "Fish", "marine ocean zoology animal sea fishing"),
        ]),
        Subject("Medicine", "medical med doctor health nursing nurse anatomy hospital premed clinical", [
            FolderSymbolLook("pulse", .pulse, "Pulse", "heartbeat cardiology heart ecg ekg physiology"),
            FolderSymbolLook("stethoscope", .stethoscope, "Stethoscope", "checkup clinic patient"),
            FolderSymbolLook("pill", .pill, "Pill", "drug pharmacy pharmacology medication"),
            FolderSymbolLook("syringe", .syringe, "Syringe", "vaccine shot injection needle immunization"),
            FolderSymbolLook("brain", .brain, "Brain", "psychology neuroscience mind mental psychiatry"),
            FolderSymbolLook("tooth", .tooth, "Tooth", "dentist dental dentistry teeth"),
            FolderSymbolLook("bone", .bone, "Bone", "skeleton orthopedics dog osteology"),
            FolderSymbolLook("eye", .eye, "Eye", "vision optometry ophthalmology sight observe"),
        ]),
        Subject("Physics and space", "physical science", [
            FolderSymbolLook("atom", .atom, "Atom", "nuclear quantum particle electron"),
            FolderSymbolLook("magnet", .magnet, "Magnet", "magnetism electromagnetism field"),
            FolderSymbolLook("newtonsCradle", .newtonsCradle, "Newton\u{2019}s cradle", "pendulum momentum mechanics energy motion"),
            FolderSymbolLook("wave", .wave, "Wave", "sine frequency oscillation sound signal signals"),
            FolderSymbolLook("prism", .prism, "Prism", "light optics refraction spectrum"),
            FolderSymbolLook("thermometer", .thermometer, "Thermometer", "temperature heat thermodynamics thermo fever weather"),
            FolderSymbolLook("planet", .planet, "Planet", "saturn astronomy space orbit"),
            FolderSymbolLook("telescope", .telescope, "Telescope", "astronomy space stars"),
            FolderSymbolLook("rocket", .rocket, "Rocket", "aerospace space launch startup astronautics"),
        ]),
        Subject("Engineering", "engineer mechanical civil design workshop", [
            FolderSymbolLook("gear", .settings, "Gear", "machine cog settings mechanism"),
            FolderSymbolLook("wrench", .wrench, "Wrench", "repair tool tools fix maintenance spanner"),
            FolderSymbolLook("hardHat", .hardHat, "Hard hat", "construction safety helmet building"),
            FolderSymbolLook("ruler", .ruler, "Ruler", "measure drafting length architecture"),
            FolderSymbolLook("bridge", .bridge, "Bridge", "truss structure structures statics"),
            FolderSymbolLook("crane", .crane, "Crane", "construction lifting building"),
            FolderSymbolLook("windTurbine", .turbine, "Wind turbine", "windmill energy power renewable aerodynamics"),
            FolderSymbolLook("cube", .cube, "Cube", "3d cad model box solid volume geometry"),
        ]),
        Subject("Circuits", "circuit circuitry electrical electronics electronic ee ece engineering", [
            FolderSymbolLook("chip", .chip, "Chip", "processor cpu microcontroller embedded hardware computer"),
            FolderSymbolLook("resistor", .resistor, "Resistor", "resistance ohm"),
            FolderSymbolLook("capacitor", .capacitor, "Capacitor", "capacitance charge farad"),
            FolderSymbolLook("inductor", .inductor, "Inductor", "coil inductance henry"),
            FolderSymbolLook("diode", .diode, "Diode", "led semiconductor rectifier"),
            FolderSymbolLook("transistor", .transistor, "Transistor", "semiconductor bjt npn amplifier"),
            FolderSymbolLook("andGate", .logicGate, "AND gate", "logic digital boolean"),
            FolderSymbolLook("opAmp", .opAmp, "Op amp", "operational amplifier analog opamp"),
            FolderSymbolLook("battery", .battery, "Battery", "power charge voltage energy"),
            FolderSymbolLook("plug", .plug, "Plug", "power outlet electricity socket"),
            FolderSymbolLook("lightning", .bolt, "Lightning", "electricity power energy bolt voltage"),
        ]),
        Subject("Programming", "program code coding computer computing cs science software developer engineering", [
            FolderSymbolLook("code", .code, "Code", "html web development script"),
            FolderSymbolLook("braces", .braces, "Braces", "json brackets syntax"),
            FolderSymbolLook("terminal", .terminal, "Terminal", "shell command console linux unix"),
            FolderSymbolLook("laptop", .laptop, "Laptop", "mac pc technology tech"),
            FolderSymbolLook("binaryTree", .binaryTree, "Binary tree", "data structures algorithms algorithm nodes graph"),
            FolderSymbolLook("branch", .branch, "Branch", "git version control github"),
            FolderSymbolLook("database", .database, "Database", "data sql storage server"),
            FolderSymbolLook("bug", .bug, "Bug", "debug debugging insect entomology"),
            FolderSymbolLook("robot", .robot, "Robot", "ai robotics machine learning automation bot"),
        ]),
        Subject("Languages and humanities", "language humanities social", [
            FolderSymbolLook("translate", .translate, "Translate", "translation spanish french chinese japanese korean german foreign linguistics vocabulary"),
            FolderSymbolLook("speech", .speech, "Speech bubble", "chat conversation speaking debate communication communications"),
            FolderSymbolLook("globe", .web, "Globe", "world geography earth international internet"),
            FolderSymbolLook("map", .map, "Map", "geography travel trip directions"),
            FolderSymbolLook("scroll", .scroll, "Scroll", "history ancient document religion"),
            FolderSymbolLook("museum", .museum, "Museum", "government politics political civics history bank column classics architecture greek"),
            FolderSymbolLook("quill", .quill, "Quill", "writing poetry poem literature english feather creative"),
            FolderSymbolLook("gavel", .gavel, "Gavel", "law legal court judge"),
            FolderSymbolLook("scales", .scales, "Scales", "justice law ethics balance compare philosophy"),
        ]),
        Subject("Arts", "art creative", [
            FolderSymbolLook("palette", .palette, "Palette", "painting color design"),
            FolderSymbolLook("paintbrush", .brushPen, "Paintbrush", "painting drawing calligraphy"),
            FolderSymbolLook("theaterMasks", .theater, "Theater masks", "drama acting play theatre"),
            FolderSymbolLook("music", .music, "Music", "song band piano choir theory"),
            FolderSymbolLook("microphone", .microphone, "Microphone", "podcast singing recording interview voice"),
            FolderSymbolLook("camera", .camera, "Camera", "photo photography pictures"),
            FolderSymbolLook("film", .film, "Film", "movie movies video cinema clapperboard"),
        ]),
        Subject("Business", "work job career office management", [
            FolderSymbolLook("briefcase.fill", .briefcase, "Briefcase", "work job internship"),
            FolderSymbolLook("barChart", .barChart, "Bar chart", "statistics data economics growth sales"),
            FolderSymbolLook("pieChart", .pieChart, "Pie chart", "budget statistics share market"),
            FolderSymbolLook("money", .money, "Money", "finance dollar economics budget bank coin accounting tax taxes"),
            FolderSymbolLook("megaphone", .megaphone, "Megaphone", "marketing announcement advertising journalism"),
        ]),
        Subject("Life", "personal hobby hobbies", [
            FolderSymbolLook("home", .home, "Home", "house family apartment rent"),
            FolderSymbolLook("people", .people, "People", "family friends team group club sociology meeting"),
            FolderSymbolLook("airplane", .plane, "Airplane", "travel trip flight vacation plane aviation"),
            FolderSymbolLook("car", .car, "Car", "driving drive vehicle auto automotive road"),
            FolderSymbolLook("food", .food, "Food", "recipe recipes cooking restaurant meal eating"),
            FolderSymbolLook("coffee", .coffee, "Coffee", "tea cafe drink break"),
            FolderSymbolLook("shopping", .shopping, "Shopping", "bag store groceries buy"),
            FolderSymbolLook("ball", .ball, "Soccer ball", "sport sports football team pe"),
            FolderSymbolLook("dumbbell", .dumbbell, "Dumbbell", "gym fitness workout exercise training pe"),
            FolderSymbolLook("gameController", .game, "Game controller", "games gaming video play"),
            FolderSymbolLook("paw", .paw, "Paw", "pet pets dog cat animal veterinary vet"),
            FolderSymbolLook("tree", .pine, "Tree", "nature forest outdoors camping environment"),
            FolderSymbolLook("mountain", .mountain, "Mountain", "hiking geology earth outdoors climbing"),
            FolderSymbolLook("sun", .sun, "Sun", "summer weather day solar"),
            FolderSymbolLook("cloud", .cloud, "Cloud", "weather meteorology sky climate"),
        ]),
    ]

    /// What is drawn and said for a symbol, or nil for one this build does
    /// not know, which is drawn as a folder.
    static func look(of symbol: FolderSymbol) -> FolderSymbolLook? { known[symbol] }

    private static let known = Dictionary(uniqueKeysWithValues: subjects.flatMap(\.looks).map { ($0.symbol, $0) })

    // MARK: Finding one

    /// The symbols every word of `query` begins a word of, or is one of with
    /// an ending, as in "circuits": those named so first, then those the
    /// words are about, then the rest of a subject of that name.
    static func found(for query: String) -> [FolderSymbolLook] {
        let asked = words(in: query)
        guard !asked.isEmpty else { return [] }
        return best { entry in
            func all(in held: [String]) -> Bool { asked.allSatisfy { word in held.contains { $0.hasPrefix(word) || means(word, $0) } } }
            return all(in: entry.name) ? 3 : all(in: entry.name + entry.words) ? 2 : all(in: entry.name + entry.words + entry.subject) ? 1 : 0
        }
    }

    /// The symbols a folder's own name asks for: Organic Chemistry a benzene
    /// ring, then the rest of Chemistry. Only a word that is plainly one of
    /// theirs counts, so a name that says nothing offers nothing.
    static func suggested(for name: String) -> [FolderSymbolLook] {
        let said = words(in: name)
        guard !said.isEmpty else { return [] }
        return best { entry in
            // The plain one is what a folder has when it is given none.
            guard entry.look.symbol != .folder else { return 0 }
            func weight(_ held: [String], whole: Int, part: Int) -> Int {
                said.reduce(0) { sum, word in
                    sum + (held.contains(word) ? whole : held.contains { means(word, $0) } ? part : 0)
                }
            }
            let own = weight(entry.name + entry.words, whole: 4, part: 3)
            return own > 0 ? own : weight(entry.subject, whole: 2, part: 1)
        }
    }

    /// Whether `said` is another way to put `word`: the start of it, as in
    /// "Chem", or that word with an ending, as in "Computers". No more than
    /// an ending, or a General Chemistry would be about a gene.
    private static func means(_ said: String, _ word: String) -> Bool {
        said.count >= 4 && word.hasPrefix(said) || word.count >= 4 && said.hasPrefix(word) && said.count - word.count <= 2
    }

    private struct Entry {
        let look: FolderSymbolLook
        let name: [String]
        let words: [String]
        let subject: [String]
    }

    private static let entries: [Entry] = subjects.flatMap { subject in
        subject.looks.map { look in
            Entry(look: look, name: words(in: look.name), words: words(in: look.words), subject: subject.words.isEmpty ? [] : words(in: subject.title + " " + subject.words))
        }
    }

    /// Those that score anything, best first, in the order they are listed
    /// where two score the same.
    private static func best(_ score: (Entry) -> Int) -> [FolderSymbolLook] {
        entries.map { ($0.look, score($0)) }.enumerated()
            .filter { $0.element.1 > 0 }
            .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }
            .map(\.element.0)
    }

    /// Lowercase and unaccented, a word at a time. A digit ends a word, so
    /// "CS101" says "cs", but one stands where it starts one, as in "3D".
    private static func words(in text: String) -> [String] {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacing("\u{2019}", with: "").replacing("'", with: "")
        var words: [String] = [], word = ""
        for character in plain {
            let isKept = character.isLetter || character.isNumber
            if !isKept || character.isNumber && word.contains(where: \.isLetter) {
                words.append(word)
                word = ""
            }
            if isKept { word.append(character) }
        }
        words.append(word)
        // The number of a course says nothing about it.
        return words.filter { $0.contains(where: \.isLetter) }
    }
}

extension FolderSymbol {
    /// A folder, for a symbol this build doesn't draw.
    var icon: Icon { FolderSymbols.look(of: self)?.icon ?? .folder }
}
