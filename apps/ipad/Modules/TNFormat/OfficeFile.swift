import Foundation

/// A file of Office's that the system draws and this app keeps the drawing of.
package enum OfficeFile: Sendable {
    case deck(SlideDeck)
    case document(WordDocument)

    package init(_ data: Data, of program: OfficeProgram) throws(OfficeFault) {
        self = switch program {
        case .powerPoint: .deck(try SlideDeck(data))
        case .word: .document(try WordDocument(data))
        }
    }

    package var program: OfficeProgram {
        switch self {
        case .deck: .powerPoint
        case .document: .word
        }
    }

    package var mimeType: String {
        switch self {
        case .deck(let deck): deck.mimeType
        case .document(let document): document.mimeType
        }
    }

    /// How many pages it comes to, where the file says. Otherwise they are
    /// counted once it is drawn.
    package var pageCount: Int? {
        guard case .deck(let deck) = self else { return nil }
        return deck.slides?.count
    }

    /// How many files it is drawn as.
    package var drawingCount: Int {
        guard case .deck(let deck) = self else { return 1 }
        return deck.drawingCount
    }

    /// One of them, a file in pieces to be put one after another.
    package func drawing(_ index: Int) throws(OfficeFault) -> [Data] {
        switch self {
        case .deck(let deck): try deck.drawing(index)
        case .document(let document): document.pieces
        }
    }

    /// Which page a link in it goes to, when it is to another page of it.
    package func page(at address: String) -> Int? {
        switch self {
        case .deck(let deck): deck.slide(at: address)
        case .document(let document): document.page(at: address)
        }
    }
}
