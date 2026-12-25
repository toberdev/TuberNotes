import Testing
@testable import TuberNotes

/// Move to Trash closes what it takes with it: the notebook itself, and
/// every notebook inside a folder going to the trash, and nothing else.
@Suite("Home: trashing what is open")
struct LibraryTrashTests {
    @Test("A notebook goes with itself and with any folder above it")
    func holdsItselfAndWhatIsInside() {
        #expect(LibraryTrash.holds(["Maths.tnb"], "Maths.tnb"))
        #expect(LibraryTrash.holds(["School"], "School/Maths.tnb"))
        #expect(LibraryTrash.holds(["School"], "School/Term 1/Maths.tnb"))
        #expect(LibraryTrash.holds(["Work", "School"], "School/Maths.tnb"))
    }

    @Test("A notebook beside it, or in a folder whose name only begins the same, stays")
    func holdsNothingElse() {
        #expect(!LibraryTrash.holds(["Maths.tnb"], "Physics.tnb"))
        #expect(!LibraryTrash.holds(["School"], "Schoolwork/Maths.tnb"))
        #expect(!LibraryTrash.holds(["School/Maths.tnb"], "School"))
        #expect(!LibraryTrash.holds([], "Maths.tnb"))
    }
}
