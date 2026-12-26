import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// Shapes and arrows past the canvas: where an arrow goes, what becomes of one
/// when its shape goes, what the words in a shape do to it, and what is kept.
@Suite("Shapes and arrows")
@MainActor
struct ShapeTests {
    private static func box(
        _ x: Double, _ y: Double, _ width: Double = 160, _ height: Double = 80, form: ShapeForm = .rounded, fill: RGBA8? = ShapeLayer.fills[0].color,
        text: String? = nil, raised: Int64? = 5_000
    ) -> Layer {
        let shape = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: width, height: height)),
            payload: .shape(ShapeLayer(width: width, height: height, form: form, fill: fill, border: ShapeLayer.lines[0].color)), raised: raised
        )
        return text.flatMap { shape.holding(words($0)) } ?? shape
    }

    private static func words(_ string: String) -> TextLayer {
        TextLayer(rect: PageRect(x: 0, y: 0, width: 100, height: 20), runs: [TextRun(string: string, style: ShapeLayer.words(from: .body))], alignment: .center)
    }

    private static func arrow(_ from: ArrowEnd, _ to: ArrowEnd, _ look: ArrowLook = ArrowLook(), raised: Int64? = 6_000) -> Layer {
        Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(from: from, to: to, look)), raised: raised)
    }

    private static func joined(_ a: Layer, _ side: ShapeSide, _ b: Layer, _ other: ShapeSide, _ look: ArrowLook = ArrowLook()) -> Layer {
        arrow(ArrowEnd(on: side, of: a)!, ArrowEnd(on: other, of: b)!, look)
    }

    private static func at(_ x: Double, _ y: Double) -> ArrowEnd { ArrowEnd(at: PagePoint(x: x, y: y)) }

    // MARK: What is kept

    @Test("A shape and an arrow keep what they say and nothing for what they don't, and one that spells out nothing is refused")
    func whatIsKept() throws {
        let plain = Self.box(10, 20, fill: nil)
        #expect(try jsonObject(try LayerFile.encode(plain))["shape"] as? NSDictionary == ["size": [160, 80], "form": "rounded", "border": "#1C2024FF"])
        let line = Self.arrow(Self.at(10, 20), ArrowEnd(on: .left, of: plain)!)
        let kept = try #require(try jsonObject(try LayerFile.encode(line))["arrow"] as? NSDictionary)
        #expect(kept == [
            "from": ["at": [10, 20]], "to": ["at": [10, 60], "layer": plain.id.raw.uuidString, "side": "left", "way": 180], "color": "#1C2024FF",
        ])
        for layer in [plain, line, Fixture.shapeLayer(), Fixture.arrowLayer()] {
            #expect(try LayerFile.decode(LayerFile.encode(layer), expecting: layer.id).get() == layer)
        }
        func reads(_ layer: Layer, _ kind: String, _ key: String, _ value: Any) throws -> Bool {
            var object = try jsonObject(try LayerFile.encode(layer)), own = try #require(object[kind] as? [String: Any])
            own[key] = value
            object[kind] = own
            return (try? LayerFile.decode(jsonData(object), expecting: layer.id).get()) != nil
        }
        #expect(try reads(plain, "shape", "line", "dashed") && !reads(plain, "shape", "line", "solid") && !reads(plain, "shape", "form", "cloud"))
        #expect(try !reads(plain, "shape", "size", [10, 80]) && !reads(plain, "shape", "fill", "#FFFFFF80"))
        #expect(try reads(line, "arrow", "heads", 2) && !reads(line, "arrow", "heads", 1) && !reads(line, "arrow", "route", "straight"))
        #expect(try !reads(line, "arrow", "scale", 1) && !reads(line, "arrow", "from", ["at": [1, 2], "side": "left", "way": 0]))
        #expect(throws: (any Error).self) { try Layer(id: LayerID(), transform: .translation(x: 1, y: 0), payload: line.payload).validated() }
    }

    // MARK: The way an arrow goes

    @Test("An arrow leaves a shape and meets one square to its side, however it goes, and its head is at the end it points at", arguments: ArrowRoute.allCases)
    func ways(route: ArrowRoute) throws {
        let a = Self.box(100, 100), b = Self.box(400, 300)
        let course = try #require(Self.joined(a, .right, b, .top, ArrowLook(route: route)).arrow).course
        let first = try #require(course.points.first), last = try #require(course.points.last)
        if route == .straight {
            #expect(course.points.count == 2)
        } else {
            let out = course.points[1], into = course.points[course.points.count - 2]
            #expect(out.x > first.x && abs(out.y - first.y) < abs(out.x - first.x) * 0.2, "out to the right")
            #expect(into.y < last.y && abs(into.x - last.x) < abs(into.y - last.y) * 0.2, "in from above")
        }
        #expect(first.x == 260 + ArrowCourse.gap && first.y == 140 && last.x == 480 && last.y == 300 - ArrowCourse.gap)
        #expect(course.heads.boundingBoxOfPath.insetBy(dx: -0.01, dy: -0.01).contains(last) && !course.heads.boundingBoxOfPath.contains(first))
        // The line ends inside the head, so its square end is not seen past
        // the point.
        #expect(!course.line.boundingBoxOfPath.contains(last))
        let both = try #require(Self.joined(a, .right, b, .top, ArrowLook(route: route, isTwoHeaded: true)).arrow).course
        #expect(both.heads.boundingBoxOfPath.insetBy(dx: -0.01, dy: -0.01).contains(first))
    }

    @Test("A stepped arrow goes along the page's sides, turns no more than it has to, and never runs back over itself")
    func steps() throws {
        let a = Self.box(300, 300)
        for (x, y) in [(600, 300), (0, 300), (300, 600), (300, 0), (600, 600), (0, 0), (600, 0), (0, 600)] {
            let b = Self.box(Double(x), Double(y))
            for from in ShapeSide.allCases {
                for to in ShapeSide.allCases {
                    let points = try #require(Self.joined(a, from, b, to, ArrowLook(route: .stepped)).arrow).course.points
                    #expect(points.count <= 6, "\(from) to \(to) at \(x), \(y): \(points)")
                    for (p, q) in zip(points, points.dropFirst()) { #expect(abs(p.x - q.x) < 0.01 || abs(p.y - q.y) < 0.01, "\(from) to \(to): \(points)") }
                    for n in points.indices.dropFirst(2) {
                        let one = CGVector(dx: points[n - 1].x - points[n - 2].x, dy: points[n - 1].y - points[n - 2].y)
                        let two = CGVector(dx: points[n].x - points[n - 1].x, dy: points[n].y - points[n - 1].y)
                        #expect(one.dx * two.dx + one.dy * two.dy > -0.01, "\(from) to \(to) at \(x), \(y) doubles back: \(points)")
                    }
                }
            }
        }
        let level = try #require(Self.joined(a, .right, Self.box(600, 300), .left, ArrowLook(route: .stepped)).arrow).course.points
        #expect(level.count == 2, "straight across where that will do: \(level)")
    }

    @Test("An arrow with no length, or shorter than its heads, is drawn without going wrong")
    func short() throws {
        for route in ArrowRoute.allCases {
            for length in [0.0, 0.5, 6, 14] {
                let arrow = ArrowLayer(from: Self.at(100, 100), to: Self.at(100 + length, 100), ArrowLook(route: route, isTwoHeaded: true)), course = arrow.course
                let box = course.line.boundingBoxOfPath.union(course.heads.boundingBoxOfPath)
                #expect(course.points.allSatisfy { $0.x.isFinite && $0.y.isFinite } && (box.isNull || box.width.isFinite && box.width < 400), "\(route) \(length)")
                _ = try Layer(id: LayerID(), transform: .identity, payload: .arrow(arrow)).validated()
            }
        }
    }

    @Test("Each side of every form is on its outline, and turns with it")
    func sides() throws {
        for form in ShapeForm.allCases {
            let shape = Self.box(100, 100, form.size.width, form.size.height, form: form)
            let turned = try #require(shape.moved(by: PageRotation.clockwise.transform(width: 612, height: 792)))
            for side in ShapeSide.allCases {
                for layer in [shape, turned] {
                    let port = try #require(layer.port(side)), edge = try #require(layer.shapeOutline).copy(strokingWithWidth: 5, lineCap: .round, lineJoin: .round, miterLimit: 1)
                    #expect(edge.contains(CGPoint(x: port.at.x, y: port.at.y)), "\(form) \(side)")
                }
                let was = try #require(shape.port(side)).way, now = try #require(turned.port(side)).way
                #expect(abs(remainder(now - was - 90, 360)) < 1e-6, "\(form) \(side) \(was) \(now)")
            }
        }
    }

    // MARK: Staying on

    private func pageWith(_ name: String, _ layers: [Layer]) async throws -> (Scratch, Notebook, PageID) {
        let (scratch, notebook, page) = try await readyPage(name)
        try notebook.insertLayers(layers, on: page)
        return (scratch, notebook, page)
    }

    private func layers(_ notebook: Notebook, _ page: PageID) throws -> [Layer] { try #require(notebook.state(of: page)?.content).layers }

    @Test("An arrow's end goes where its shape goes, in the shape's own step, and one undo takes back both")
    func following() async throws {
        let a = Self.box(60, 100), b = Self.box(400, 100), line = Self.joined(a, .right, b, .left)
        let (scratch, notebook, page) = try await pageWith("shape-follow", [a, b, line])
        #expect(notebook.transformLayer(on: page, layer: b.id, to: .unitSquare(to: PageRect(x: 380, y: 400, width: 160, height: 80))) == .accepted)
        #expect(try layers(notebook, page)[2].arrow?.to.at == PagePoint(x: 380, y: 440) && layers(notebook, page)[2].arrow?.from == line.arrow?.from)
        #expect(notebook.nextUndo == .move)
        #expect(notebook.undo() == page)
        #expect(try layers(notebook, page) == [a, b, line])
        // By its line it stays, and by a lasso with one of the two it bends.
        #expect(notebook.moveRectLayer(on: page, layer: line.id, to: PagePoint(x: 0, y: 0)) != .accepted)
        guard case .accepted = notebook.editSelection(on: page, .region([], [a.id, line.id]), edit: .transform(.translation(x: 0, y: 200))) else {
            Issue.record("it did not move")
            return
        }
        let now = try layers(notebook, page)
        #expect(now[2].arrow?.from.at == PagePoint(x: 220, y: 340) && now[2].arrow?.to.at == PagePoint(x: 400, y: 140) && now == now.joined)
        withExtendedLifetime(scratch) {}
    }

    @Test("Its shape deleted, an arrow stays and lets go; the undo joins them again; a locked arrow follows and a locked shape can be joined")
    func lettingGo() async throws {
        let a = Self.box(60, 100), b = Self.box(400, 100).withLock(true), line = Self.joined(a, .right, b, .left)
        let (scratch, notebook, page) = try await pageWith("shape-delete", [a, b, line])
        #expect(notebook.deleteLayer(a.id, on: page) == .accepted)
        var now = try layers(notebook, page)
        #expect(now.map(\.id) == [b.id, line.id] && now[1].arrow?.from == ArrowEnd(at: PagePoint(x: 220, y: 140)) && now[1].arrow?.to == line.arrow?.to)
        #expect(notebook.nextUndo == .deleting && notebook.undo() == page)
        #expect(try layers(notebook, page) == [a, b, line])
        #expect(notebook.setLayerLock(line.id, on: page, locked: true) == .accepted)
        #expect(notebook.transformLayer(on: page, layer: a.id, to: a.transform.concatenating(.translation(x: 0, y: 50))) == .accepted)
        now = try layers(notebook, page)
        #expect(now[2].locked && now[2].arrow?.from.at == PagePoint(x: 220, y: 190))
        withExtendedLifetime(scratch) {}
    }

    @Test("Copied with its shapes an arrow is on the copies; without one, that end is loose: duplicate, a page's copy, a paste elsewhere")
    func copies() async throws {
        let a = Self.box(60, 100, text: "Glucose"), b = Self.box(400, 100), line = Self.joined(a, .right, b, .left)
        let (scratch, notebook, page) = try await pageWith("shape-copy", [a, b, line])
        guard case .accepted(let whole) = notebook.editSelection(on: page, .region([], [a.id, b.id, line.id]), edit: .duplicate(.translation(x: 16, y: 16))) else {
            Issue.record("no copy")
            return
        }
        var now = try layers(notebook, page)
        let copies = now.filter { whole.layerIDs.contains($0.id) }, twin = try #require(copies.last?.arrow)
        #expect(copies.count == 3 && twin.from.hold?.layer == copies[0].id && twin.to.hold?.layer == copies[1].id && now == now.joined)
        #expect(copies[0].shape?.text?.string == "Glucose")
        #expect(notebook.undo() == page)
        guard case .accepted(let part) = notebook.editSelection(on: page, .region([], [a.id, line.id]), edit: .duplicate(.translation(x: 16, y: 16))) else {
            Issue.record("no copy")
            return
        }
        now = try layers(notebook, page)
        let loose = try #require(now.first { part.layerIDs.contains($0.id) && $0.arrow != nil }?.arrow)
        #expect(loose.from.hold.map { part.layerIDs.contains($0.layer) } == true && loose.to == ArrowEnd(at: PagePoint(x: 416, y: 156)))
        #expect(notebook.undo() == page)

        let twinPage = try await notebook.duplicatePage(page)
        notebook.windowChanged(to: [page, twinPage])
        try await waitUntil { notebook.state(of: twinPage)?.content != nil }
        let copied = try layers(notebook, twinPage)
        #expect(copied[2].arrow?.held == [copied[0].id, copied[1].id] && Set(copied.map(\.id)).isDisjoint(with: [a.id, b.id, line.id]))

        let (other, second, there) = try await readyPage("shape-copy-there")
        try await second.pasteSelection(Ink(), layers: [b, line], assets: [:], from: notebook.notebookID, on: there, centredOn: PagePoint(x: 300, y: 300)) { true }
        let pasted = try layers(second, there)
        #expect(pasted.count == 2 && pasted[1].arrow?.held == [pasted[0].id] && pasted[1].arrow?.from.hold == nil && pasted == pasted.joined)
        withExtendedLifetime((scratch, other)) {}
    }

    @Test("Saved and opened again they are what they were, and a page rotated takes the arrows round with the shapes")
    func savedAndTurned() async throws {
        let a = Self.box(60, 100, text: "Glucose"), b = Self.box(400, 300, form: .oval), line = Self.joined(a, .right, b, .top, ArrowLook(route: .curved))
        let (scratch, notebook, page) = try await pageWith("shape-save", [a, b, line])
        try notebook.rotatePage(page, by: .clockwise)
        let turned = try layers(notebook, page)
        #expect(turned == turned.joined && turned[2].arrow?.held == [a.id, b.id] && turned[0].shape == a.shape)
        #expect(await notebook.close() == .clean)
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        #expect(try layers(again, page) == turned && again.itemCounts(on: page)[.shape] == 3)
        #expect(await again.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("Drawn from a side it is one step, an end pulled is one step, and an arrow already locked is left alone")
    func drawing() async throws {
        let a = Self.box(60, 100), b = Self.box(400, 300)
        let (scratch, notebook, page) = try await pageWith("shape-draw", [a, b])
        let made = try #require(notebook.draw(.new(ArrowLayer(from: ArrowEnd(on: .right, of: a)!, to: ArrowEnd(on: .left, of: b)!, ArrowLook())), on: page))
        #expect(notebook.nextUndo == .added(.arrow))
        #expect(try layers(notebook, page).last?.id == made && layers(notebook, page).last?.raised != nil)
        #expect(notebook.draw(.end(made, .to, Self.at(300, 500)), on: page) == made)
        #expect(try layers(notebook, page).last?.arrow?.held == [a.id])
        #expect(notebook.undo() == page && notebook.undo() == page)
        #expect(try layers(notebook, page) == [a, b])
        #expect(notebook.redo() == page && notebook.setLayerLock(made, on: page, locked: true) == .accepted)
        #expect(notebook.draw(.end(made, .to, Self.at(300, 500)), on: page) == nil)
        #expect(notebook.restyle(made, on: page, .route(.curved)) != .accepted)
        withExtendedLifetime(scratch) {}
    }

    // MARK: Words

    @Test("Words lie in the middle of every form, inside it, and one with no room for them is made taller and never narrower")
    func room() throws {
        for form in ShapeForm.allCases {
            for string in ["Pyruvate", "a good deal more than there is any room for in something this small, set to its width and run on"] {
                let layer = Self.box(100, 100, form.size.width, form.size.height, form: form, text: string), shape = try #require(layer.shape), text = try #require(shape.text)
                let room = form.room(CGSize(width: shape.width, height: shape.height))
                #expect(shape.width == form.size.width && shape.height >= form.size.height, "\(form)")
                #expect(abs(text.rect.rect.midX - room.midX) < 0.01 && abs(text.rect.rect.midY - room.midY) < 0.01 && text.rect.height <= room.height + 0.02, "\(form)")
                #expect(layer.placement.ty == 100 && abs(layer.shapeScale - 1) < 1e-9)
                _ = try layer.validated()
            }
        }
    }

    @Test("A corner pulled reshapes it with its words, its border and its corners the size they are, and stops at the words")
    func reshaping() throws {
        let layer = Self.box(100, 100, text: "Citric acid cycle")
        let wide = try #require(layer.reshaped(to: .unitSquare(to: PageRect(x: 100, y: 100, width: 320, height: 80))))
        #expect(wide.shape?.width == 320 && wide.shape?.text?.runs == layer.shape?.text?.runs && abs(wide.shapeScale - 1) < 1e-9)
        let small = try #require(layer.reshaped(to: .unitSquare(to: PageRect(x: 100, y: 100, width: 60, height: 20)))), shape = try #require(small.shape)
        #expect(shape.width == 60 && shape.height > 60, "three lines of words: \(shape.height)")
        #expect(layer.reshaped(to: .unitSquare(to: PageRect(x: 0, y: 0, width: 10, height: 10))) == nil)
        // Made larger with other things, all of it is.
        let twice = try #require(layer.moved(by: PageSpaceTransform(a: 2, b: 0, c: 0, d: 2, tx: 0, ty: 0)))
        #expect(twice.shape == layer.shape && abs(twice.shapeScale - 2) < 1e-9)
    }

    @Test("Typed in, a shape gets its words and grows for them as they are typed; none typed leaves it as it was; an arrow's are about its middle")
    func typing() async throws {
        let a = Self.box(60, 100), b = Self.box(400, 100), line = Self.joined(a, .right, b, .left)
        let (scratch, notebook, page) = try await pageWith("shape-type", [a, b, line])
        func open(_ layer: LayerID) async throws -> TextEditStart {
            _ = notebook.drainChanges()
            notebook.beginTextEditing(on: page, layer: layer, typing: TextTyping(style: .body.with(size: 30), alignment: .leading, mode: .markdown))
            var start: TextEditStart?
            try await waitUntil {
                for case .textEditingBegan(page, let begun) in notebook.drainChanges() { start = begun }
                return start != nil
            }
            return try #require(start)
        }
        let start = try await open(a.id)
        #expect(start.text.alignment == .center && start.text.mode == .free && start.paper?.begins?.size == 18)
        #expect(notebook.makeRoom(on: page, below: 0, by: 40) == .infinity)
        #expect(try layers(notebook, page)[0].shape?.height == 120 && layers(notebook, page)[2].arrow?.from.at.y == 160)
        notebook.endTextEditing(on: page, layer: a.id, start.text)
        #expect(try layers(notebook, page)[0].shape?.text == nil)
        _ = try await open(a.id)
        notebook.endTextEditing(on: page, layer: a.id, Self.words("Glucose"))
        #expect(try layers(notebook, page)[0].shape?.text?.string == "Glucose" && notebook.nextUndo == .typing)

        let on = try await open(line.id)
        #expect(on.paper?.middle == .arrow && on.text.rect.width == ArrowLayer.widest)
        notebook.endTextEditing(on: page, layer: line.id, Self.words("2 ATP"))
        let text = try #require(try layers(notebook, page)[2].arrow?.text)
        #expect(text.string == "2 ATP" && text.rect.width < 80 && abs(text.rect.rect.midX) < 0.01 && abs(text.rect.rect.midY) < 0.01)
        #expect(notebook.undo() == page)
        #expect(try layers(notebook, page)[2].arrow?.text == nil)
        withExtendedLifetime(scratch) {}
    }

    // MARK: Out of ink

    private static let pen = InkEngine.defaults(.ball, color: RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF))

    /// A stroke round `path`, as a hand draws one: `wobble` off it here and there.
    private static func round(_ path: CGPath, wobble: Double = 0, stops: Double = 1) -> InkStroke {
        var points: [CGPoint] = [], last = CGPoint.zero
        func line(to end: CGPoint) {
            let count = max(Int(hypot(end.x - last.x, end.y - last.y) / 4), 1)
            for n in 1...count { points.append(CGPoint(x: last.x + (end.x - last.x) * Double(n) / Double(count), y: last.y + (end.y - last.y) * Double(n) / Double(count))) }
            last = end
        }
        path.applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: last = p[0]; points.append(last)
            case .addLineToPoint: line(to: p[0])
            case .addCurveToPoint:
                let from = last, (b, c, d) = (p[0], p[1], p[2])
                for n in 1...8 {
                    let t = Double(n) / 8, s = 1 - t, w = (s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t)
                    line(to: CGPoint(x: w.0 * from.x + w.1 * b.x + w.2 * c.x + w.3 * d.x, y: w.0 * from.y + w.1 * b.y + w.2 * c.y + w.3 * d.y))
                }
            default: line(to: points[0])
            }
        }
        points = points.prefix(Int(Double(points.count) * stops)).enumerated().map { n, p in CGPoint(x: p.x + wobble * sin(Double(n) / 5), y: p.y + wobble * cos(Double(n) / 7)) }
        return InkStroke.drawn(pen, through: points)
    }

    @Test("A stroke round a box, an oval, a diamond, a triangle or a hexagon can be made one, as turned as it was drawn; nothing else can, and it is one step")
    func outOfInk() async throws {
        let place = CGAffineTransform(translationX: 100, y: 200), turn = CGAffineTransform(rotationAngle: 0.3).concatenating(place)
        for (form, transform) in [(ShapeForm.rectangle, place), (.rectangle, turn), (.oval, place), (.oval, turn), (.diamond, place), (.triangle, place), (.hexagon, place)] {
            for wobble in [0.0, 1.5] {
                let made = try #require(Self.round(form.outline(form.size, by: transform), wobble: wobble).asShape(scale: 1), "\(form) \(wobble)")
                let shape = try #require(made.shape)
                #expect(shape.form == form && abs(shape.width - form.size.width) < 6 && abs(shape.height - form.size.height) < 6, "\(shape)")
                #expect(shape.fill == nil && shape.border == Self.pen.color && abs(made.shapeScale - 1) < 1e-9)
                let middle = CGPoint(x: form.size.width / 2, y: form.size.height / 2).applying(transform), at = made.placement.apply(x: 0.5, y: 0.5)
                #expect(hypot(at.x - middle.x, at.y - middle.y) < 4 && abs(atan2(made.placement.b, made.placement.a) - (transform == turn ? 0.3 : 0)) < 0.05, "\(form) \(made.placement)")
                _ = try made.validated()
            }
        }
        let box = ShapeForm.rectangle.outline(ShapeForm.rectangle.size, by: place)
        #expect(Self.round(box, stops: 0.75).asShape(scale: 1) == nil, "three sides of one")
        #expect(Self.round(ShapeForm.star.outline(ShapeForm.star.size, by: place)).asShape(scale: 1) == nil)
        #expect(TestInk.line(from: CGPoint(x: 80, y: 140), to: CGPoint(x: 180, y: 140)).asShape(scale: 1) == nil)
        #expect(Self.round(CGPath(rect: CGRect(x: 0, y: 0, width: 12, height: 12), transform: nil)).asShape(scale: 1) == nil, "too small to be one")

        let (scratch, notebook, page) = try await readyPage("shape-ink"), drawn = Self.round(box), other = TestInk.line(from: CGPoint(x: 80, y: 140), to: CGPoint(x: 180, y: 140))
        notebook.inkChanged(on: page, Ink(strokes: [drawn, other]))
        guard case .accepted(.layer(let id)) = notebook.editSelection(on: page, .region([drawn.id], []), edit: .toShape) else {
            Issue.record("it stayed ink")
            return
        }
        #expect(notebook.state(of: page)?.content?.ink.strokes.map(\.id) == [other.id] && notebook.state(of: page)?.content?.layers.map(\.id) == [id])
        #expect(notebook.editSelection(on: page, .region([other.id], []), edit: .toShape) == .refused(reason: "it was not drawn as a shape"))
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.ink.strokes.map(\.id) == [drawn.id, other.id] && notebook.state(of: page)?.content?.layers.isEmpty == true)
        withExtendedLifetime(scratch) {}
    }

    // MARK: Hits

    @Test("The middle of a shape with no fill is seen through, a filled one's is not, and an arrow is its line and its words")
    func touches() throws {
        let open = Self.box(100, 100, fill: nil), filled = Self.box(100, 100), middle = CGPoint(x: 180, y: 120), edge = CGPoint(x: 100, y: 140)
        #expect(open.isTouched(at: middle) && open.isSeenThrough(at: middle) && !open.isSeenThrough(at: edge, reach: 4) && !filled.isSeenThrough(at: middle))
        #expect(!Self.box(100, 100, fill: nil, text: "Glucose").isSeenThrough(at: CGPoint(x: 180, y: 140)), "its words are there")
        #expect(!Self.box(100, 100, 160, 100, form: .oval).isTouched(at: CGPoint(x: 104, y: 104)), "outside the oval")
        let line = Self.arrow(Self.at(100, 100), Self.at(300, 300))
        #expect(line.isTouched(at: CGPoint(x: 203, y: 200), reach: 4) && !line.isTouched(at: CGPoint(x: 260, y: 140), reach: 10))
        let named = line.with(try #require(line.arrow).holding(Self.words("no oxygen")))
        #expect(named.isTouched(at: CGPoint(x: 230, y: 204)) && !line.isTouched(at: CGPoint(x: 230, y: 204)))
    }

    // MARK: Seen, found and sent

    @Test("Drawn, a shape has its fill, its border and what is written over it, and an arrow goes from one to the other")
    func pictures() async throws {
        let a = Self.box(60, 100, fill: ShapeLayer.fills[1].color), b = Self.box(400, 100, fill: nil), line = Self.joined(a, .right, b, .left)
        let (scratch, notebook, page) = try await pageWith("shape-pictures", [a, b, line])
        let record = try #require(notebook.index.record(of: page)), over = TestInk.line(from: CGPoint(x: 80, y: 140), to: CGPoint(x: 180, y: 140), width: 10).renewed(at: 9_000)
        let data = try #require(await notebook.renderer.snapshot(
            geometry: record.geometry, paper: record.paper, layers: try layers(notebook, page), ink: Ink(strokes: [over]), region: nil,
            width: Int(record.width), height: Int(record.height)
        ))
        let image = try #require(UIImage(data: data)?.cgImage)
        #expect(pixel(image, x: 140, y: 120).b < 0xD8 && pixel(image, x: 140, y: 120).r > 0xF0, "the fill")
        #expect(pixel(image, x: 140, y: 140).r < 0x40, "the ink over it")
        #expect(pixel(image, x: 60, y: 140).r < 0x80, "the border")
        #expect(pixel(image, x: 480, y: 140).r > 0xF0 && pixel(image, x: 480, y: 140).b > 0xF0, "nothing in the open one")
        #expect(pixel(image, x: 300, y: 140).r < 0x80 && pixel(image, x: 300, y: 120).r > 0xF0, "the arrow")
        let copied = try #require(Renderer.picture(ofShapes: [a, b, line], with: Ink()).flatMap { UIImage(data: $0)?.cgImage })
        #expect(abs(copied.width - 2 * 504) <= 12 && Renderer.picture(ofShapes: [a, Fixture.textLayer()], with: Ink()) == nil)
        withExtendedLifetime(scratch) {}
    }

    /// How far apart two colors look: a step of 2 is only just seen side by
    /// side.
    private static func apart(_ a: RGBA8, _ b: RGBA8) -> Double {
        func lab(_ color: RGBA8) -> [Double] {
            func linear(_ value: UInt8) -> Double {
                let part = Double(value) / 255
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            let (r, g, b) = (linear(color.red), linear(color.green), linear(color.blue))
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            return [
                0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
            ]
        }
        return 100 * sqrt(zip(lab(a), lab(b)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +))
    }

    @Test("On a dark page the six fills are told apart from each other and from every dark paper, none is darker than the page, and words read on them")
    func nightFills() async throws {
        #expect(ShapeLayer.nightFills.count == ShapeLayer.fills.count)
        let dark = PageAppearance.dark, shown = ShapeLayer.fills.map { dark.draws(fill: $0.color) }
        for (n, fill) in shown.enumerated() {
            let name = ShapeLayer.fills[n].name
            for other in shown[(n + 1)...] { #expect(Self.apart(fill, other) > 7, "\(name) and \(other.hex)") }
            for ground in [PaperColor.white, .dark, .yellow, .green, .blue] {
                let paper = dark.fill(.color(ground))
                #expect(Self.apart(fill, paper) > 7 && Theme.luminance(fill) > Theme.luminance(paper), "\(name) on \(paper.hex)")
            }
            for line in ShapeLayer.lines { #expect(Theme.contrast(dark.draws(line.color), fill) > 2.3, "\(line.name) round \(name)") }
            #expect(Theme.contrast(dark.draws(ShapeLayer.lines[0].color), fill) > 7, "words on \(name)")
        }
        #expect(PageAppearance.light.draws(fill: ShapeLayer.fills[0].color) == .white)

        // As it is drawn.
        let a = Self.box(60, 100, fill: ShapeLayer.fills[0].color)
        let (scratch, notebook, page) = try await pageWith("shape-night", [a]), record = try #require(notebook.index.record(of: page))
        let picture = try #require(await notebook.renderer.composite(
            geometry: record.geometry, paper: record.paper, layers: try layers(notebook, page), scale: 1, appearance: .dark
        ))
        let drawn = try #require(picture.raised.first), inside = pixel(drawn.image, x: 80 - Int(drawn.rect.x), y: 120 - Int(drawn.rect.y))
        #expect(abs(Int(inside.r) - Int(shown[0].red)) <= 2 && abs(Int(inside.b) - Int(shown[0].blue)) <= 2)
        withExtendedLifetime(scratch) {}
    }

    @Test("Their words are read where they are on the page, for Search and Ask, and set aside when they change")
    func search() throws {
        let a = Self.box(60, 100, text: "Glucose"), b = Self.box(400, 100), line = Self.joined(a, .right, b, .left)
        let named = line.with(try #require(line.arrow).holding(Self.words("2 ATP")))
        let found = try #require(PageReader.typed(a)?.first), on = try #require(PageReader.typed(named)?.first)
        #expect(found.text == "Glucose" && a.placement.contains(PagePoint(x: found.region.rect.midX, y: found.region.rect.midY)))
        #expect(on.text == "2 ATP" && abs(on.region.rect.midX - 310) < 2 && abs(on.region.rect.midY - 140) < 4)
        #expect(PageReader.typed(b) == nil && PageReader.typed(line) == nil)
    }

    @Test("Where a drag leaves an arrow behind, the page's pictures are without it, and with every other thing")
    func whileDragged() async throws {
        let a = Self.box(60, 100, raised: 5_000), b = Self.box(400, 300, raised: 5_001), line = Self.joined(a, .right, b, .left)
        let (scratch, notebook, page) = try await pageWith("shape-drag", [a, b, line])
        #expect([a, b, line].arrowsFollowing([a.id]) == [line.id] && [a, b, line].arrowsFollowing([line.id]) == [line.id])
        #expect([a, b, line].arrowsFollowing([a.id, b.id, line.id]).isEmpty && [a, b, line].arrowsFollowing([a.id, b.id]) == [line.id])
        let parts = try #require(await notebook.movingLayers(on: page, [a.id]))
        #expect(parts.map(\.raised) == [5_000, 6_000], "the shape's, and the arrow's own")
        #expect(parts[0].image.width > 100 && parts[1].image.width == 1 && parts[1].below == nil && parts[1].above == nil)
        withExtendedLifetime(scratch) {}
    }

    // MARK: On a board, and by the editor

    @Test("On a whiteboard a shape is as large on the screen as on a page and an arrow as heavy, and neither is typed on")
    func onABoard() async throws {
        let open = try await OpenBoard.new("board-shape")
        try await open.load([open.board])
        let notebook = open.notebook
        let id = try notebook.addShape(.diamond, ShapeLook(), on: open.board, shown: PageRect(x: -400, y: -300, width: 800, height: 600))
        let line = try notebook.addArrow(ArrowLook(), on: open.board, shown: nil)
        let layers = try #require(notebook.state(of: open.board)?.content?.layers), zoom = notebook.camera(of: open.board).zoom
        #expect(abs(layers[0].shapeScale - 1 / zoom) < 1e-9 && abs(layers[1].arrow!.scale - 1 / zoom) < 1e-9)
        notebook.beginTextEditing(on: open.board, layer: id)
        #expect(notebook.state(of: open.board)?.content?.textEditing == nil)
        try notebook.requirePlace(for: [Self.box(0, 0, text: "words")], on: open.board)
        try notebook.requirePlace(for: [Fixture.noteLayer()], on: open.board)
        #expect(throws: (any Error).self, "past the board's edge") { try notebook.requirePlace(for: [Self.box(70_000, 0)], on: open.board) }
        #expect(notebook.moveRectLayer(on: open.board, layer: line, to: PagePoint(x: 10, y: 10)) == .accepted)
        #expect(await notebook.close() == .clean)
        let again = try await open.reopened()
        again.windowChanged(to: [open.board])
        try await waitUntil { again.state(of: open.board)?.content != nil }
        #expect(again.state(of: open.board)?.content?.layers.count == 2)
        #expect(await again.close() == .clean)
    }

    @Test("What the card changes is one step, and the next shape and the next arrow look the same")
    func theCard() async throws {
        let store = MemoryPaletteStore(), palette = ToolPalette(store: store)
        let (scratch, notebook, page) = try await readyPage("shape-card")
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: palette, theme: .slate)
        editor.insertShape(.hexagon)
        let first = try #require(notebook.state(of: page)?.content?.layers.first), black = ToolColor.black.rgba
        #expect(first.shape?.form == .hexagon && first.shapeLook == ShapeLook(border: black) && editor.lastInserted == first.id)
        editor.restyle(.fill(nil))
        #expect(notebook.state(of: page)?.content?.layers.first == first, "nothing is selected")
        binding.styledSelected(on: page, StyledSelection(layer: first, isLow: false))
        for change in [ShapeChange.fill(ShapeLayer.fills[2].color), .color(ShapeLayer.lines[1].color), .line(.dotted), .route(.stepped)] { editor.restyle(change) }
        let look = ShapeLook(fill: ShapeLayer.fills[2].color, border: ShapeLayer.lines[1].color, line: .dotted)
        #expect(notebook.state(of: page)?.content?.layers.first?.shapeLook == look && editor.styled?.layer.shapeLook == look)
        #expect(palette.shapeLook == look && palette.arrowLook == ArrowLook(color: black, route: .stepped), "from a shape, how the next arrow goes")
        editor.insertShape(.star)
        editor.insertArrow()
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers[1].shapeLook == look && layers[2].arrowLook == ArrowLook(color: black, route: .stepped))
        #expect(notebook.undo() == page && notebook.undo() == page && notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers.first?.shape?.line == .solid)
        #expect(try JSONDecoder().decode(ToolPaletteRecord.self, from: JSONEncoder().encode(palette.carried)).shape == look)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }
}
