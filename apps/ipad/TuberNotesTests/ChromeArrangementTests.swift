import Foundation
import Testing
@testable import TuberNotes

/// How a person arranged the editor's chrome: one record under
/// `tn.editorArrangement`, read whole or not at all, short of a control only
/// as a map is short of an entry (`Docs/Contract.md`, *The chrome is the
/// person's to arrange*).
@Suite("The chrome's arrangement")
@MainActor
struct ChromeArrangementTests {
    @Test("The built-in places every control each layout offers once, and draws the rows the design fixes")
    func builtInIsTheDesign() {
        let builtIn = EditorArrangement.builtIn
        #expect(builtIn.isValid)
        #expect(builtIn.placingEveryItem == builtIn, "the built-in leaves no control unplaced")
        for layout in EditorLayout.allCases {
            let placed = EditorArrangement.places(of: layout).flatMap { builtIn[layout].items(in: $0) }
            #expect(placed.sorted { $0.order < $1.order } == EditorArrangement.items(of: layout))
        }
        let toolbar = BarEntry.run(builtIn.topRow.items(in: .toolbar))
        #expect(toolbar == [
            .item(.pen), .item(.highlighter), .item(.eraser), .item(.lasso), .item(.text), .item(.insert),
            .divider, .item(.widths), .divider, .item(.colours),
        ], "the top row's toolbar is divided where its kinds change, as the default row was")
        #expect(BarEntry.run(builtIn.topRow.items(in: .trailing)) == [.item(.undo), .item(.redo), .divider, .item(.ask)])
        #expect(BarEntry.run(builtIn.topRow.items(in: .leading)) == [.item(.home), .item(.pages)])
        #expect(BarEntry.run(builtIn.classic.items(in: .style)) == [.item(.widths), .divider, .item(.colours)])
        #expect(BarEntry.run(builtIn.classic.items(in: .trailing)) == [.item(.addPage), .item(.ask), .item(.more)])
        #expect(builtIn.classic.items(in: .tray) == [.bucket, .tape, .ruler, .zoomWindow])
        #expect(builtIn.classic.items(in: .leading) == [.pages, .undo, .redo], "Classic's undo and redo are in the tool row")
        #expect(builtIn.classic.items(in: .under).isEmpty, "nothing hangs under Classic's bars as it comes")
        #expect(builtIn.topRow.items(in: .tray) == [.addPage, .more, .bucket, .tape, .ruler, .zoomWindow], "the top row reaches a page through Insert, and paint bucket through the pen")
    }

    @Test("A divider stands wherever two neighbours are of different kinds, wherever they are put")
    func dividersAreDerived() {
        #expect(BarEntry.run([]) == [])
        #expect(BarEntry.run([.home, .pages, .undo, .redo]) == [.item(.home), .item(.pages), .divider, .item(.undo), .item(.redo)])
        #expect(BarEntry.run([.undo, .pen, .redo]) == [.item(.undo), .divider, .item(.pen), .divider, .item(.redo)])
    }

    @Test("Every entry a run draws has a key of its own, so an entry leaving takes only its own view")
    func keys() {
        let rows = [
            BarEntry.run(EditorArrangement.builtIn.topRow.items(in: .toolbar)),
            BarEntry.run([.undo, .pen, .redo, .widths, .ask, .colours, .home]),
            BarEntry.run(ChromeItem.allCases),
        ]
        for row in rows {
            let keys = BarEntry.keyed(row).map(\.id)
            #expect(Set(keys).count == keys.count, "\(keys)")
            #expect(BarEntry.keyed(row).map(\.entry) == row)
        }
    }

    @Test("A move counts the run without the control, and the tray keeps the controls' own order")
    func moves() {
        var placement = EditorArrangement.builtIn.topRow
        placement.move(.undo, to: .leading, at: 2)
        #expect(placement.items(in: .leading) == [.home, .pages, .undo])
        #expect(placement.items(in: .trailing) == [.redo, .ask])
        placement.move(.undo, to: .leading, at: 0)
        #expect(placement.items(in: .leading) == [.undo, .home, .pages])
        placement.move(.redo, to: .tray, at: 0)
        placement.move(.eraser, to: .tray, at: 99)
        #expect(placement.items(in: .tray) == [.redo, .addPage, .more, .bucket, .tape, .eraser, .ruler, .zoomWindow])
        #expect(placement.index(of: .pages) == 2)
        #expect(placement.place(of: .eraser) == .tray)
    }

    @Test("An arrangement this build cannot draw is unreadable, whole")
    func unreadable() {
        var twice = EditorArrangement.builtIn
        twice.topRow.places[.leading] = [.home, .pages, .undo]
        #expect(!twice.isValid, "undo in two places")

        var noSuchPlace = EditorArrangement.builtIn
        noSuchPlace.topRow.places[.style] = [.more]
        noSuchPlace.topRow.places[.tray] = [.addPage]
        #expect(!noSuchPlace.isValid, "the top row has no style place")

        var homeless = EditorArrangement.builtIn
        homeless.topRow.move(.home, to: .tray, at: 0)
        #expect(!homeless.isValid, "nothing else in the top row goes back to the library")

        var classicHome = EditorArrangement.builtIn
        classicHome.classic.move(.home, to: .under, at: 0)
        #expect(!classicHome.isValid, "Classic's library is the tab row's")

        for record in [twice, noSuchPlace, homeless, classicHome] {
            #expect(AppDesk.readable(record) == .builtIn)
        }
        #expect(AppDesk.readable(nil) == .builtIn, "nothing saved opens on the built-in")
    }

    @Test("A record short of a control puts it where the built-in does, and keeps the rest")
    func shortOfAControl() {
        var short = EditorArrangement.historyLeading
        short.topRow.places[.toolbar]?.removeAll { $0 == .colours }
        short.classic.places[.under] = nil
        short.classic.places[.style] = [.colours]
        #expect(short.isValid)
        let read = AppDesk.readable(short)
        #expect(read.topRow.items(in: .toolbar).last == .colours)
        #expect(read.topRow.items(in: .leading) == [.home, .pages, .undo, .redo], "the person's own arrangement is kept")
        #expect(read.classic.items(in: .style) == [.colours, .widths])
        #expect(read.classic.items(in: .leading) == [.pages, .undo, .redo])
    }

    @Test("A tap in the tray puts a control back before what follows it in the built-in")
    func putBack() {
        var placement = EditorArrangement.builtIn.topRow
        placement.move(.eraser, to: .tray, at: 0)
        let (place, index) = EditorArrangement.putBack(.eraser, in: placement, layout: .topRow)
        #expect(place == .toolbar)
        #expect(index == 2, "after the pen and the highlighter, before the lasso")

        placement.move(.lasso, to: .trailing, at: 0)
        placement.move(.text, to: .trailing, at: 0)
        placement.move(.insert, to: .trailing, at: 0)
        #expect(EditorArrangement.putBack(.eraser, in: placement, layout: .topRow) == (.toolbar, 2), "before the widths, the first control that follows it still on the toolbar")

        // Add page has no place in the built-in top row: it goes with the
        // page's other actions.
        let back = EditorArrangement.putBack(.addPage, in: EditorArrangement.builtIn.topRow, layout: .topRow)
        #expect(back == (.trailing, 3))
    }

    @Test("The ruler and the zoom window have no button until one is added, which goes after the lasso wherever that is, and a whiteboard has it too", arguments: [
        ChromeItem.ruler, .zoomWindow,
    ])
    func waiting(_ item: ChromeItem) {
        for layout in EditorLayout.allCases {
            var placement = EditorArrangement.builtIn[layout]
            #expect(placement.place(of: item) == .tray)
            placement.move(.lasso, to: .trailing, at: 0)
            #expect(EditorArrangement.putBack(item, in: placement, layout: layout) == (.trailing, 1))
            placement.move(.lasso, to: .tray, at: 0)
            #expect(EditorArrangement.putBack(item, in: placement, layout: layout).0 == .trailing, "with the page's other actions")
        }
        #expect(EditorArrangement.placing(item).isValid)
        #expect(EditorArrangement.placing(item).topRow.over(true).items(in: .toolbar).contains(item))
    }

    @Test("Over a notebook open to read only, what is left on the bars reads, and the arrangement is as it was")
    func reading() {
        let reads: Set<ChromeItem> = [.home, .pages, .ask, .more]
        for layout in EditorLayout.allCases {
            let own = EditorArrangement.placing(.ruler)[layout], shown = own.over(false, isReading: true)
            for place in ChromePlace.allCases {
                #expect(shown.items(in: place) == own.items(in: place).filter(reads.contains))
            }
            #expect(own.over(false) == own)
            #expect(own.over(true).place(of: .ask) == .trailing, "a board can be asked about too")
            #expect(Set(ChromePlace.allCases.flatMap(own.over(true, isReading: true).items)).isSubset(of: reads))
        }
    }

    @Test("Paint bucket has no button until one is added, which goes after the pen, and an arrangement kept before it is the person's own")
    func paintBucket() throws {
        for layout in EditorLayout.allCases {
            #expect(EditorArrangement.builtIn[layout].place(of: .bucket) == .tray)
            var placement = EditorArrangement.builtIn[layout]
            let (place, index) = EditorArrangement.putBack(.bucket, in: placement, layout: layout)
            placement.move(.bucket, to: place, at: index)
            let row = placement.items(in: .toolbar)
            #expect(row.firstIndex(of: .bucket) == row.firstIndex(of: .pen)! + 1)
        }
        var before = EditorArrangement.historyLeading
        for layout in EditorLayout.allCases { before[layout].places[.tray]?.removeAll { $0 == .bucket } }
        let read = AppDesk.readable(before)
        #expect(read.topRow.place(of: .bucket) == .tray && read.classic.place(of: .bucket) == .tray)
        #expect(read.topRow.items(in: .leading) == [.home, .pages, .undo, .redo])
    }

    @Test("Tape waits in the tray, goes after the highlighter when it is added, and joins an arrangement kept before it there")
    func tape() throws {
        for layout in EditorLayout.allCases {
            #expect(EditorArrangement.builtIn[layout].place(of: .tape) == .tray)
            var placement = EditorArrangement.builtIn[layout]
            let (place, index) = EditorArrangement.putBack(.tape, in: placement, layout: layout)
            placement.move(.tape, to: place, at: index)
            let row = placement.items(in: .toolbar)
            #expect(row.firstIndex(of: .tape) == row.firstIndex(of: .highlighter)! + 1)
            #expect(placement.over(true).place(of: .tape) == .toolbar, "a board has answers to hide too")
        }
        var before = EditorArrangement.historyLeading
        for layout in EditorLayout.allCases { before[layout].places[.tray]?.removeAll { $0 == .tape } }
        let read = AppDesk.readable(before)
        #expect(read.topRow.place(of: .tape) == .tray && read.classic.place(of: .tape) == .tray)
    }

    @Test("Only the top row's Home must stay out of the tray")
    func whatCanBeLeftOut() {
        #expect(!EditorArrangement.canLeaveOut(.home, in: .topRow))
        for item in ChromeItem.allCases where item != .home {
            #expect(EditorArrangement.canLeaveOut(item, in: .topRow))
        }
        for item in EditorArrangement.items(of: .classic) {
            #expect(EditorArrangement.canLeaveOut(item, in: .classic))
        }
    }

    @Test("The record is a map from each place to its run, by name")
    func recordShape() throws {
        let bytes = try PropertyListEncoder().encode(EditorArrangement.historyLeading)
        let plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        let topRow = try #require(plist["topRow"] as? [String: Any])
        let places = try #require(topRow["places"] as? [String: [String]])
        #expect(places["leading"] == ["home", "pages", "undo", "redo"])
        #expect(places["trailing"] == ["ask"])

        var unknown = plist
        var row = topRow
        row["places"] = ["leading": ["home", "sideways"]]
        unknown["topRow"] = row
        let written = try PropertyListSerialization.data(fromPropertyList: unknown, format: .binary, options: 0)
        #expect(throws: (any Error).self, "a control this build has no case for does not decode") {
            try PropertyListDecoder().decode(EditorArrangement.self, from: written)
        }
    }

    @Test("An arrangement kept with the magic lasso is read without it, and the rest is the person's own")
    func aRetiredControl() throws {
        let bytes = try PropertyListEncoder().encode(EditorArrangement.historyLeading)
        var plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        for layout in ["topRow", "classic"] {
            var placement = try #require(plist[layout] as? [String: Any])
            var places = try #require(placement["places"] as? [String: [String]])
            places[layout == "topRow" ? "toolbar" : "tray", default: []].insert("magicLasso", at: 0)
            placement["places"] = places
            plist[layout] = placement
        }
        let kept = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let read = try PropertyListDecoder().decode(EditorArrangement.self, from: kept)
        #expect(read == EditorArrangement.historyLeading)
        #expect(AppDesk.readable(read) == EditorArrangement.historyLeading.placingEveryItem)
    }

    @Test("A carried control lands after every control whose centre the finger has passed, and carried out of every place it goes back")
    func carrying() {
        let arranging = ChromeArranging(layout: .topRow, draft: EditorArrangement.builtIn.topRow)
        // The leading capsule, the trailing one and the tray, laid out.
        arranging.places = [
            .leading: CGRect(x: 0, y: 0, width: 300, height: 44),
            .toolbar: CGRect(x: 0, y: 52, width: 500, height: 44),
            .trailing: CGRect(x: 600, y: 0, width: 140, height: 44),
            .tray: CGRect(x: 100, y: 900, width: 500, height: 120),
        ]
        arranging.items = [
            .home: CGRect(x: 4, y: 0, width: 44, height: 44),
            .pages: CGRect(x: 49, y: 0, width: 44, height: 44),
            .undo: CGRect(x: 604, y: 0, width: 44, height: 44),
            .redo: CGRect(x: 649, y: 0, width: 44, height: 44),
            .ask: CGRect(x: 694, y: 0, width: 44, height: 44),
        ]
        arranging.lift(.undo, from: CGPoint(x: 620, y: 20), at: CGPoint(x: 620, y: 20))
        #expect(arranging.carried == .undo)

        arranging.carry(to: CGPoint(x: 80, y: 22), animation: .linear(duration: 0))
        #expect(arranging.draft.items(in: .leading) == [.home, .pages, .undo], "past Pages' centre")
        arranging.carry(to: CGPoint(x: 60, y: 22), animation: .linear(duration: 0))
        #expect(arranging.draft.items(in: .leading) == [.home, .undo, .pages], "short of it")

        arranging.carry(to: CGPoint(x: 400, y: 500), animation: .linear(duration: 0))
        #expect(arranging.draft == EditorArrangement.builtIn.topRow, "out of every place, back where it was")

        arranging.carry(to: CGPoint(x: 300, y: 950), animation: .linear(duration: 0))
        #expect(arranging.draft.items(in: .tray) == [.undo, .addPage, .more, .bucket, .tape, .ruler, .zoomWindow])
        let dropped = arranging.drop(at: CGPoint(x: 300, y: 950), animation: .linear(duration: 0))
        #expect(dropped.items(in: .tray).contains(.undo))
        #expect(EditorArrangement(topRow: dropped, classic: EditorArrangement.builtIn.classic).isValid)

        // Home cannot be left out of the top row: over the tray, it stays.
        arranging.lift(.home, from: CGPoint(x: 20, y: 20), at: CGPoint(x: 20, y: 20))
        arranging.carry(to: CGPoint(x: 300, y: 950), animation: .linear(duration: 0))
        #expect(arranging.draft.place(of: .home) == .leading)
        arranging.cancel(animation: .linear(duration: 0))
        #expect(arranging.carried == nil)
    }

    @Test("A toolbar standing on a side takes a control by height, not by width")
    func standing() {
        let arranging = ChromeArranging(layout: .topRow, draft: EditorArrangement.builtIn.topRow)
        arranging.places = [.toolbar: CGRect(x: 16, y: 100, width: 44, height: 500)]
        arranging.standing = [.toolbar]
        arranging.items = [
            .pen: CGRect(x: 16, y: 104, width: 44, height: 44),
            .highlighter: CGRect(x: 16, y: 149, width: 44, height: 44),
            .eraser: CGRect(x: 16, y: 194, width: 44, height: 44),
            .undo: CGRect(x: 700, y: 0, width: 44, height: 44),
        ]
        arranging.lift(.undo, from: CGPoint(x: 720, y: 20), at: CGPoint(x: 720, y: 20))
        let target = arranging.target(at: CGPoint(x: 38, y: 180))
        #expect(target?.0 == .toolbar)
        #expect(target?.1 == 2, "below the highlighter's centre, above the eraser's")
    }
}
