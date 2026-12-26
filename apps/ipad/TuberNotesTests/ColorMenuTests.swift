import SwiftUI
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TuberNotes
import UIKit

/// Colors picked up and let go: what is seen while one is carried, what letting
/// go does, and what undoing it puts back.
@Suite("Carrying a color")
@MainActor
struct ColorMenuTests {
    private func color(_ rgb: UInt32) -> ToolColor { ToolColor(rgba: RGBA8(rgba: rgb << 8 | 0xFF)) }

    private let one: ColorPalette
    private let two: ColorPalette
    private let menu: ColorMenu
    private var book: ColorBook { menu.book }

    init() {
        func colors(_ rgb: [UInt32]) -> [PaletteColor] { rgb.map { PaletteColor(ToolColor(rgba: RGBA8(rgba: $0 << 8 | 0xFF))) } }
        one = ColorPalette(name: "One", colors: colors([1, 2, 3]))
        two = ColorPalette(name: "Two", colors: colors([3, 4]))
        let book = ColorBook()
        book.adopt(ColorRecord(palettes: [one, two], toolbar: colors([1, 4, 9])))
        menu = ColorMenu(book: book)
    }

    /// The colors at `site` while one is carried, by number, and 0 for the gap.
    private func shown(_ site: ColorMenu.Site) -> [UInt32] {
        menu.shown(at: site, book.colors(in: site.place!).map(\.color)).map { $0.map { $0.rgba.rgba >> 8 } ?? 0 }
    }
    private func kept(_ place: ColorBook.Place) -> [UInt32] { book.colors(in: place).map { $0.color.rgba.rgba >> 8 } }

    @Test("Up onto the toolbar, a color has a gap there and stays in its palette")
    func ontoTheToolbar() {
        menu.lift(color(2), from: .menu(one.id))
        #expect(shown(.menu(one.id)) == [1, 0, 3])
        menu.carry(over: .slot(.toolbar, 1))
        #expect(shown(.toolbar) == [1, 0, 4, 9])
        #expect(shown(.menu(one.id)) == [1, 2, 3])
        let landing = menu.letGo()
        #expect(landing?.site == .toolbar && landing?.index == 1)
        #expect(menu.isLanding(color(2), at: .toolbar))
        #expect(kept(.toolbar) == [1, 2, 4, 9] && kept(.palette(one.id)) == [1, 2, 3])
        menu.landed()
        #expect(!menu.isLanding(color(2), at: .toolbar))
    }

    @Test("Between palettes a color moves, and along its own it changes places")
    func betweenPalettes() {
        menu.lift(color(1), from: .menu(one.id))
        menu.carry(over: .slot(.menu(two.id), 1))
        #expect(shown(.menu(two.id)) == [3, 0, 4] && shown(.menu(one.id)) == [2, 3])
        _ = menu.letGo()
        menu.landed()
        #expect(kept(.palette(two.id)) == [3, 1, 4] && kept(.palette(one.id)) == [2, 3])

        menu.lift(color(3), from: .menu(one.id))
        menu.carry(over: .slot(.menu(one.id), 0))
        #expect(shown(.menu(one.id)) == [0, 2])
        _ = menu.letGo()
        #expect(kept(.palette(one.id)) == [3, 2])
    }

    @Test("Let go over the page a color is gone, and Undo puts it back until something else changes")
    func away() {
        menu.lift(color(2), from: .menu(one.id))
        menu.carry(over: .away)
        #expect(shown(.menu(one.id)) == [1, 3])
        #expect(menu.letGo() == nil)
        menu.landed()
        #expect(kept(.palette(one.id)) == [1, 3])
        #expect(menu.notice?.words == "Color removed" && menu.canUndo)
        menu.undo()
        #expect(kept(.palette(one.id)) == [1, 2, 3] && menu.notice == nil)

        menu.takeOut(color(2), of: one.id)
        book.rename(two.id, to: "Three")
        #expect(!menu.canUndo)
        menu.undo()
        #expect(kept(.palette(one.id)) == [1, 3])
    }

    @Test("Off the toolbar, a color no palette has goes into one, and says which")
    func offTheToolbar() {
        menu.lift(color(9), from: .toolbar)
        menu.carry(over: .away)
        #expect(shown(.toolbar) == [1, 4])
        _ = menu.letGo()
        menu.landed()
        #expect(kept(.toolbar) == [1, 4] && kept(.palette(one.id)) == [1, 2, 3, 9])
        #expect(menu.notice?.words == "Off the toolbar, and kept in One")
        menu.undo()
        #expect(kept(.toolbar) == [1, 4, 9] && kept(.palette(one.id)) == [1, 2, 3])
    }

    @Test("A full toolbar takes no more, and says so")
    func full() {
        for n in UInt32(20)..<24 { book.putOnToolbar(color(n)) }
        menu.lift(color(2), from: .menu(one.id))
        menu.carry(over: .full)
        #expect(shown(.menu(one.id)) == [1, 0, 3])
        let landing = menu.letGo()
        #expect(landing?.site == .menu(one.id) && landing?.index == 1)
        #expect(kept(.toolbar).count == 7 && menu.notice?.words == "The toolbar has room for seven")
    }

    @Test("Choosing, a tap takes a color off the toolbar and the next goes where it was")
    func choosing() {
        menu.chooseForToolbar()
        #expect(shown(.strip) == [1, 4, 9])
        menu.choose(color(4))
        #expect(kept(.toolbar) == [1, 9] && shown(.strip) == [1, 0, 9])
        #expect(shown(.toolbar) == [1, 9], "the bar itself has no gap in it")
        #expect(menu.notice == nil, "a tap puts it back")
        menu.choose(color(2))
        #expect(kept(.toolbar) == [1, 2, 9] && shown(.strip) == [1, 2, 9])
        menu.choose(color(3))
        #expect(kept(.toolbar) == [1, 2, 9, 3], "with no gap, at the end")
        #expect(kept(.palette(one.id)) == [1, 2, 3] && kept(.palette(two.id)) == [3, 4])

        // One no palette has is kept in one, which is said and can be undone.
        menu.choose(color(9))
        #expect(kept(.palette(one.id)) == [1, 2, 3, 9])
        #expect(menu.notice?.words == "Kept in One" && menu.canUndo)
        menu.undo()
        #expect(kept(.toolbar) == [1, 2, 9, 3] && menu.gap == nil)

        // Every one can come off.
        for n in [1, 2, 9, 3] as [UInt32] { menu.choose(color(n)) }
        #expect(kept(.toolbar).isEmpty)
        for n in UInt32(20)..<27 { menu.choose(color(n)) }
        menu.choose(color(1))
        #expect(kept(.toolbar) == Array(20..<27) && menu.notice?.words == "The toolbar has room for seven")
    }

    @Test("Choosing ends with the menu, and the gap with a color carried")
    func choosingEnds() {
        menu.cameUp()
        menu.chooseForToolbar()
        menu.choose(color(1))
        #expect(menu.gap == 0)
        menu.lift(color(9), from: .strip)
        menu.carry(over: .slot(.strip, 0))
        #expect(menu.gap == nil)
        #expect(shown(.strip) == [0, 4] && shown(.toolbar) == [0, 4], "room is made on the bar too")
        _ = menu.letGo()
        menu.landed()
        #expect(kept(.toolbar) == [9, 4])
        menu.choose(color(4))
        menu.wentAway()
        #expect(!menu.isChoosing && menu.gap == nil)
    }

    @Test("What is under the finger: a place in a palette, the toolbar, the menu round them, or the page")
    func underTheFinger() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 600, height: 600)
        window.isHidden = false
        func add(_ frame: CGRect) -> UIView {
            let view = UIView(frame: frame)
            window.addSubview(view)
            return view
        }
        let side = ColorCell.side, floor = menu.floor
        let bar = add(CGRect(x: 100, y: 0, width: side * 3, height: side))
        let panel = add(CGRect(x: 100, y: 100, width: 300, height: 300))
        let grid = add(CGRect(x: 110, y: 120, width: side * 2, height: side * 2))
        let here = UUID(), going = UUID()
        let run = ColorFloor.Ground(view: bar, shape: .row, reach: UIEdgeInsets(top: -20, left: -20, bottom: -20, right: -20))
        // Another notebook's toolbar goes as this one comes, and is heard last.
        let old = add(CGRect(x: 400, y: 0, width: side * 3, height: side))
        floor.put(ColorFloor.Ground(view: old, shape: .row, reach: .zero), at: .toolbar, by: going)
        floor.put(run, at: .toolbar, by: here)
        floor.put(ColorFloor.Ground(view: old, shape: .row, reach: .zero), at: .toolbar, by: going)
        #expect(floor.grounds[.toolbar]?.view === bar)
        floor.take(going)
        #expect(floor.grounds[.toolbar]?.view === bar)
        floor.put(ColorFloor.Ground(view: grid, shape: .grid(2), reach: .zero), at: .menu(one.id), by: UUID())
        floor.covers[UUID()] = ColorFloor.Cover(view: panel)

        let found = floor.color(at: CGPoint(x: 110 + side * 0.5, y: 120 + side * 1.5), in: { _ in true }, of: menu, loose: nil)
        #expect(found?.color == color(3) && found?.index == 2 && found?.site == .menu(one.id))
        #expect(floor.color(at: CGPoint(x: 100 + side * 1.5, y: 10), in: { $0 == .toolbar }, of: menu, loose: nil)?.color == color(4))
        #expect(floor.color(at: CGPoint(x: 110 + side * 1.5, y: 120 + side * 1.5), in: { _ in true }, of: menu, loose: nil) == nil)

        let carried = ColorMenu.Carried(color: color(2), from: .menu(one.id))
        #expect(floor.target(at: CGPoint(x: 100 + side * 1.5, y: side + 10), for: carried, in: book) == .slot(.toolbar, 1))
        // The last place, past the end of a run that loses the one carried.
        #expect(floor.target(at: CGPoint(x: 110 + side * 1.5, y: 120 + side * 1.5), for: carried, in: book) == .slot(.menu(one.id), 2))
        #expect(floor.target(at: CGPoint(x: 390, y: 390), for: carried, in: book) == .back)
        #expect(floor.target(at: CGPoint(x: 500, y: 500), for: carried, in: book) == .away)
        // In the menu the toolbar's are found past the gap in them, and not at it.
        let strip = add(CGRect(x: 110, y: 220, width: side * 7, height: side))
        floor.put(ColorFloor.Ground(view: strip, shape: .grid(7), reach: .zero), at: .strip, by: UUID())
        menu.chooseForToolbar()
        menu.choose(color(4))
        func inStrip(_ n: Double) -> ToolColor? { floor.color(at: CGPoint(x: 110 + side * (n + 0.5), y: 230), in: { $0 == .strip }, of: menu, loose: nil)?.color }
        #expect(inStrip(0) == color(1) && inStrip(1) == nil && inStrip(2) == color(9))
        menu.choose(color(4))
        menu.stopChoosing()
        // The color in hand is not anywhere to be taken from.
        #expect(floor.target(at: CGPoint(x: 500, y: 500), for: ColorMenu.Carried(color: color(8), from: .loose), in: book) == .back)

        // A palette that goes on past the menu's foot is not under the page there.
        let scroll = UIScrollView(frame: CGRect(x: 100, y: 420, width: 300, height: 50))
        window.addSubview(scroll)
        let half = UIView(frame: CGRect(x: 0, y: 20, width: side * 2, height: side * 2))
        scroll.addSubview(half)
        floor.put(ColorFloor.Ground(view: half, shape: .grid(2), reach: UIEdgeInsets(top: -side, left: 0, bottom: 0, right: 0)), at: .menu(two.id), by: UUID())
        let first = ColorMenu.Carried(color: color(1), from: .menu(one.id))
        #expect(floor.target(at: CGPoint(x: 105, y: 460), for: first, in: book) == .slot(.menu(two.id), 0))
        #expect(floor.target(at: CGPoint(x: 105, y: 480), for: first, in: book) == .away)
        window.isHidden = true
    }

    @Test("The box on the page stays in its room, and its name stays under the finger from palette to palette")
    func theBox() {
        let room = FloatingRoom(area: CGRect(x: 10, y: 100, width: 800, height: 900))
        let small = ColorPalette(name: "Small", colors: Array(ColorPalette.everyday.colors.prefix(3))), large = ColorPalette.everyday
        var place = ColorBoxPlace(palette: large.id)
        // Let go past the room's foot.
        place.stand(at: place.frame(of: 20, in: room).offsetBy(dx: -300, dy: 900), in: room)
        let first = place.frame(of: 20, in: room)
        #expect(room.area.contains(first) && first.maxY == room.area.maxY)
        place.show(small, after: large, in: room)
        #expect(place.palette == small.id)
        let next = place.frame(of: 3, in: room)
        #expect(abs(next.minY - first.minY) < 0.01 && abs(next.minX - first.minX) < 0.01 && next.height < first.height)
        place.show(large, after: small, in: room)
        #expect(abs(place.frame(of: 20, in: room).minY - first.minY) < 0.01)
        // Down where only the small one fits, the large one goes up as far as it must.
        place.palette = small.id
        place.stand(at: place.frame(of: 3, in: room).offsetBy(dx: 0, dy: 900), in: room)
        place.show(large, after: small, in: room)
        #expect(place.frame(of: 20, in: room).maxY == room.area.maxY)
    }

    @Test("The toolbar's colors are where they are seen", arguments: [ToolbarSlot.top, .leading])
    func onTheToolbar(at slot: ToolbarSlot) async throws {
        let workspace = Workspace()
        let title = "Colors \(UUID().uuidString.prefix(4))"
        let made = try await workspace.library.store.createNotebook(named: title, in: "")
        let editor = try #require(await workspace.open(path: made.id, name: title))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let before = workspace.toolbarSlot
        defer { workspace.toolbarSlot = before }
        workspace.toolbarSlot = slot
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.frame = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        shown.isHidden = false
        defer { shown.isHidden = true }
        editor.select(.ink(editor.lastPen))

        let floor = workspace.colorMenu.floor, book = workspace.colorMenu.book
        try await waitUntil { floor.grounds[.toolbar]?.view?.window === shown }
        for (index, color) in book.toolbar.enumerated() {
            let center = try #require(floor.grounds[.toolbar]?.center(of: index))
            let found = floor.color(at: center, in: { $0 == .toolbar }, of: workspace.colorMenu, loose: nil)
            #expect(found?.color == color.color && found?.index == index, "\(center) \(String(describing: floor.grounds[.toolbar]?.view))")
        }
        let run = try #require(floor.grounds[.toolbar]?.view)
        #expect(max(run.bounds.width, run.bounds.height) == CGFloat(book.toolbar.count) * ColorCell.side)
        #expect(min(run.bounds.width, run.bounds.height) == GlassMetrics.editor.control)
    }
}
