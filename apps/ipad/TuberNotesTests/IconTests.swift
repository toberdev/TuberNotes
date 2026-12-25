import Testing
@testable import TNModel
import UIKit

@Suite("Icons")
struct IconTests {
    /// `Icon.swift` and the catalog are written together, so a case with no
    /// symbol means one was changed by hand. It would draw as nothing.
    @Test("Every icon has its symbol", arguments: Icon.allCases)
    func everyIconIsInTheCatalog(icon: Icon) throws {
        let image = try #require(UIImage(named: icon.rawValue, in: Icon.bundle, compatibleWith: nil))
        #expect(image.isSymbolImage)
    }
}
