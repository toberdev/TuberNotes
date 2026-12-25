import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNModel
@testable import TuberNotes
import UIKit

/// The picture the eyedropper reads, taken off real pages, and the loupe's
/// way of following a hand.
@Suite("The eyedropper over pages")
@MainActor
final class EyedropperCanvasTests: HostingSuite {
    private let orange = RGBA8(red: 0xC9, green: 0x6A, blue: 0x1B, alpha: 0xFF)

    private func close(_ one: RGBA8, _ other: RGBA8) -> Bool {
        [(one.red, other.red), (one.green, other.green), (one.blue, other.blue)].allSatisfy { abs(Int($0) - Int($1)) <= 2 }
    }

    /// A page with a thick orange line at 300 down and a photo in the corner.
    private func page(_ appearance: PageAppearance, scrolling: PageScrolling = .builtIn, count: Int = 1) throws -> (PagedCanvasController, [PageDescriptor]) {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter, scrolling: scrolling)
        runtime.apply(CanvasEnvironment(tool: .pen(testPen), theme: .slate, appearance: appearance, scrolling: scrolling))
        let pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        let pen = InkEngine.defaults(.ball, color: orange).width(mm: 6)
        let ink = Ink(strokes: [InkStroke.drawn(pen, through: (0..<20).map { CGPoint(x: 100 + Double($0) * 15, y: 300) })])
        for page in pages {
            runtime.installContent(.editable(id: page.id, ink: ink, layers: [imageLayer(x: 40, y: 40)], composite: nil, inkSeq: InkSeq(1)))
        }
        runtime.view.layoutIfNeeded()
        return (runtime, pages)
    }

    private func glass(_ point: CGPoint, _ runtime: PagedCanvasController, _ page: PageDescriptor) throws -> CGPoint {
        let place = try #require(runtime.placeOnGlass(of: page.id))
        return CGPoint(x: place.origin.x + point.x * place.zoom, y: place.origin.y + point.y * place.zoom)
    }

    @Test("Ink, paper, the ground and a photo's place are read where they are on the glass", arguments: [PageAppearance.light, .dark])
    func readsThePage(_ appearance: PageAppearance) throws {
        let (runtime, pages) = try page(appearance)
        let picture = try #require(runtime.pictureShown())
        #expect(picture.size == runtime.view.bounds.size)
        let ink = picture.color(at: try glass(CGPoint(x: 240, y: 300), runtime, pages[0]))
        #expect(close(ink, appearance.draws(orange)), "\(ink.hex)")
        #expect(close(picture.color(at: try glass(CGPoint(x: 240, y: 500), runtime, pages[0])), appearance.fill(.color(.white))))
        #expect(close(picture.color(at: CGPoint(x: 1, y: 1)), Theme.slate.ground))
        #expect(picture.source(at: try glass(CGPoint(x: 60, y: 60), runtime, pages[0])) == .photo)
        #expect(picture.source(at: try glass(CGPoint(x: 240, y: 300), runtime, pages[0])) == .page)
        _ = runtime.retireAll()
    }

    @Test("In one long scroll the pages in view are all in it")
    func readsAStrip() throws {
        var scrolling = PageScrolling.builtIn
        scrolling.turning = .continuous
        scrolling.direction = .vertical
        let (runtime, pages) = try page(.light, scrolling: scrolling, count: 3)
        // A second page's line on the screen beside the first page's foot.
        let place = try #require(runtime.placeOnGlass(of: pages[1].id))
        runtime.scrollView.contentOffset.y += place.origin.y + 300 * place.zoom - 400
        runtime.view.layoutIfNeeded()
        let picture = try #require(runtime.pictureShown())
        let second = try glass(CGPoint(x: 240, y: 300), runtime, pages[1])
        #expect(runtime.view.bounds.contains(second), "\(second)")
        #expect(close(picture.color(at: second), orange))
        _ = runtime.retireAll()
    }

    @Test("Nothing is read while the Pencil is on a page")
    func notUnderThePencil() throws {
        let (runtime, pages) = try page(.light)
        let canvas = try #require(runtime.canvases[pages[0].id])
        penDown(on: canvas)
        #expect(runtime.pictureShown() == nil)
        penUp(on: canvas)
        #expect(runtime.pictureShown() != nil)
        _ = runtime.retireAll()
    }

    @Test("Over a finger the point is clear of it, and every point down to the foot of the screen can be reached")
    func overAFinger() {
        let height = 1210.0
        #expect(LoupeTouches.point(over: CGPoint(x: 5, y: 600), height: height) == CGPoint(x: 5, y: 600 - LoupeTouches.lift))
        let foot = LoupeTouches.point(over: CGPoint(x: 5, y: height), height: height).y
        #expect(abs(foot - height) < 0.001, "\(foot)")
        var last = -LoupeTouches.lift - 1
        for y in stride(from: 0.0, through: height, by: 1) {
            let next = LoupeTouches.point(over: CGPoint(x: 0, y: y), height: height).y
            #expect(next > last && next - last < 2, "it goes with the finger, and never jumps")
            last = next
        }
    }
}
