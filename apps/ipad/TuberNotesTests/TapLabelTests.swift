import CoreGraphics
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

@Suite("What an undo says")
@MainActor
struct TapLabelTests {
    private func words(_ edit: UndoneEdit?) -> String {
        EditorViewModel.TapNote(says: edit.map { .undid($0) } ?? .nothingToUndo, place: .zero, serial: 1).words
    }

    @Test("It counts what it took back, and says when there was nothing")
    func counts() {
        #expect(words(.strokes(1)) == "Undid 1 stroke")
        #expect(words(.strokes(12)) == "Undid 12 strokes")
        #expect(words(.added(.image)) == "Undid a photo")
        #expect(words(nil) == "Nothing to undo")
    }

    @Test("It is beside the fingers, on the other side where there is no room, and never under the chrome or off the screen")
    func place() {
        let label = CGSize(width: 150, height: 40), size = CGSize(width: 834, height: 1194)
        let clear = UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 0)
        func at(_ fingers: CGRect) -> CGRect {
            let offset = TapLabel.place(label, beside: fingers, in: size, clear: clear)
            return CGRect(origin: CGPoint(x: offset.width, y: offset.height), size: label)
        }
        let middle = CGRect(x: 300, y: 500, width: 60, height: 10)
        #expect(at(middle) == CGRect(x: 392, y: 485, width: 150, height: 40))
        let right = CGRect(x: 740, y: 500, width: 60, height: 10)
        #expect(at(right).maxX < right.minX)
        for x in stride(from: 0.0, through: 834, by: 60) {
            for y in stride(from: 0.0, through: 1194, by: 60) {
                let place = at(CGRect(x: x, y: y, width: 60, height: 10))
                #expect(place.minX >= 0 && place.maxX <= size.width && place.minY >= clear.top && place.maxY <= size.height - clear.bottom)
            }
        }
    }
}
