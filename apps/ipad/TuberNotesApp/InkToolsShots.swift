import CoreGraphics
import Foundation
import SwiftUI
import TNEditor
import TNModel
import UIKit

/// Which ink tool a `-TNInkTools` shot shows. A `…Drag` shot leaves the
/// lasso in flight, before the Pencil lifts. `fills` is paint bucket's
/// drawing, and `fillsOpen` that with a tap where nothing is closed. `tape` has
/// answers under strips of it, one lifted, and `tapeSelected` one of them
/// picked by the lasso. `sticky` has three notes on a page, one of them folded,
/// `stickySelected` one of them picked, and `stickyTyping` typed on. `photo`
/// has one that is written on, picked up, and `crop` that being cropped.
/// `shapes` is a chart, `shapeSelected` and `arrowSelected` one thing of it with
/// its card, `table` has two written in, `tableSelected`, `tableColumn` and
/// `tableRow` one of them picked up and a part of it, `tableTyping` a cell typed
/// in, and `tablePicker` Insert's rows and columns. `elementsShapes` the panel open on its shapes over that page, and
/// `elements` the panel on some that are saved. `layers` is a drawing in three
/// with their panel open, `layersCard` that with what can be done to one, and
/// `layersNone` with every one hidden or locked.
enum InkToolsShot: String {
    case erasers, highlighter, freehandDrag, freehand, rectangleDrag, rectangle, drawAndHold, bite, fills, fillsOpen
    case tape, tapeSelected
    case sticky, stickySelected, stickyTyping
    case photo, crop
    case shapes, shapeSelected, arrowSelected, elementsShapes, elements
    case table, tableSelected, tableColumn, tableRow, tableTyping, tablePicker
    case layers, layersCard, layersNone
}

#if DEBUG
/// The `-TNInkTools` shots, drawn by script on a blank page once it is up:
/// the same strokes a hand would draw, through the canvas's own entry
/// points, so what the screenshot shows is what the canvas does.
@MainActor
enum InkToolsShots {
    static func pose(_ shot: InkToolsShot, on editor: EditorViewModel, in workspace: Workspace) {
        Task { @MainActor in
            guard await editor.readyToPose() else { return }
            switch shot {
            case .erasers: erasers(editor)
            case .highlighter: highlighter(editor)
            case .freehandDrag, .freehand: lasso(editor, .freehand, lifting: shot == .freehand)
            case .rectangleDrag, .rectangle: lasso(editor, .rectangle, lifting: shot == .rectangle)
            case .drawAndHold: drawAndHold(editor)
            case .bite: bite(editor)
            case .fills: fills(editor)
            case .fillsOpen:
                fills(editor)
                tap(editor, 560, 620)
            case .tape: await tape(editor)
            case .tapeSelected:
                await tape(editor)
                editor.selectLasso()
                editor.tapForScreenshot(at: CGPoint(x: 200, y: 208))
            case .sticky: await sticky(editor)
            case .stickySelected:
                await sticky(editor)
                editor.selectLasso()
                editor.tapForScreenshot(at: CGPoint(x: 440, y: 390))
            case .stickyTyping:
                await sticky(editor)
                editor.selectText()
                editor.tapForScreenshot(at: CGPoint(x: 440, y: 430))
            case .photo: await photo(editor)
            case .crop:
                await photo(editor)
                editor.poseCrop()
            case .shapes: editor.poseShapes()
            case .shapeSelected, .arrowSelected:
                editor.poseShapes()
                editor.selectLasso()
                try? await Task.sleep(for: .seconds(1))
                editor.tapForScreenshot(at: shot == .shapeSelected ? CGPoint(x: 230, y: 105) : CGPoint(x: 300, y: 345))
            case .elementsShapes:
                editor.poseShapes()
                workspace.perform(.insert(.elements))
            case .elements:
                await elements(editor, in: workspace)
            case .table, .tableSelected, .tableColumn, .tableRow:
                await table(editor)
                if shot != .table { editor.poseTable(column: shot == .tableColumn ? 1 : nil, row: shot == .tableRow ? 2 : nil) }
            case .tableTyping:
                await table(editor)
                editor.selectText()
                editor.tapForScreenshot(at: CGPoint(x: 480, y: 330))
            case .tablePicker:
                await table(editor)
                workspace.perform(.insert(.table))
            case .layers, .layersCard:
                await layers(editor)
                workspace.perform(.layers)
            case .layersNone:
                await layers(editor)
                for ply in editor.plies?.all ?? [] where !ply.isLocked { editor.editPlies(.hide(ply.id, ply.name == "Labels")) }
                for ply in editor.plies?.all ?? [] where ply.takesWriting { editor.editPlies(.lock(ply.id, true)) }
                workspace.perform(.layers)
            }
        }
    }

    /// A word's worth of loops: `width` long, `height` tall, from `origin`.
    private static func scribble(at origin: CGPoint, width: Double = 120, height: Double = 26, turns: Double = 9) -> [CGPoint] {
        stride(from: 0.0, through: 1, by: 1.0 / 260).map { u in
            let a = u * 2 * .pi * turns
            return CGPoint(x: origin.x + u * width + 7 * cos(a), y: origin.y + height / 2 * sin(a))
        }
    }

    private static func line(from a: CGPoint, to b: CGPoint, steps: Int = 60, wobble: Double = 0) -> [CGPoint] {
        (0...steps).map { i in
            let u = Double(i) / Double(steps)
            return CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u + wobble * sin(u * 23))
        }
    }

    /// Three rows of handwriting-sized words, for the lasso and the
    /// highlighter to work on.
    private static func words(_ editor: EditorViewModel, rows: [Double], from x: Double = 70) {
        editor.select(.ink(.ball))
        for y in rows {
            var left = x
            for width in [90.0, 130, 70, 110] {
                editor.poseStroke(through: scribble(at: CGPoint(x: left, y: y), width: width, height: 16, turns: width / 12))
                left += width + 26
            }
        }
    }

    /// The same scribble three times, crossed by Stroke, Standard and
    /// Precision in turn; under them, a thick band's top edge passed over by
    /// Standard and by Precision.
    private static func erasers(_ editor: EditorViewModel) {
        editor.select(.ink(.brush))
        editor.setWidth(.thick)
        let columns = [70.0, 250, 430]
        for x in columns {
            editor.poseStroke(through: line(from: CGPoint(x: x, y: 150), to: CGPoint(x: x + 120, y: 150)))
            editor.poseStroke(through: scribble(at: CGPoint(x: x, y: 200)))
            editor.poseStroke(through: line(from: CGPoint(x: x, y: 250), to: CGPoint(x: x + 120, y: 250)))
        }
        editor.select(.ink(.highlighter))
        editor.setWidth(.thick)
        editor.poseStroke(through: line(from: CGPoint(x: 70, y: 340), to: CGPoint(x: 290, y: 340)))
        editor.poseStroke(through: line(from: CGPoint(x: 330, y: 340), to: CGPoint(x: 550, y: 340)))
        for (x, mode) in zip(columns, [EraserMode.stroke, .standard, .precision]) {
            editor.selectEraser(mode)
            editor.setWidth(.medium)
            editor.poseStroke(through: line(from: CGPoint(x: x + 50, y: 172), to: CGPoint(x: x + 70, y: 228), steps: 40))
        }
        for (x, mode) in [(70.0, EraserMode.standard), (330, .precision)] {
            editor.selectEraser(mode)
            editor.poseStroke(through: line(from: CGPoint(x: x + 30, y: 330), to: CGPoint(x: x + 190, y: 330), steps: 80))
        }
        editor.select(.ink(.ball))
    }

    /// Four highlights under four rows: a wobbly line with the switch on, the
    /// same with it off, a curve, and a curve held still at its end.
    private static func highlighter(_ editor: EditorViewModel) {
        let rows = [150.0, 230, 310, 390]
        words(editor, rows: rows)
        editor.select(.ink(.highlighter))
        func straighten(_ on: Bool) {
            guard case .ink(.highlighter, var preset) = editor.tool else { return }
            preset.drawsStraight = on
            editor.setInkPreset(preset)
        }
        straighten(true)
        editor.poseStroke(through: line(from: CGPoint(x: 66, y: rows[0] + 4), to: CGPoint(x: 540, y: rows[0] + 8), steps: 120, wobble: 3))
        straighten(false)
        editor.poseStroke(through: line(from: CGPoint(x: 66, y: rows[1] + 4), to: CGPoint(x: 540, y: rows[1] + 8), steps: 120, wobble: 3))
        straighten(true)
        let arc = { (y: Double) in (0...120).map { i -> CGPoint in
            let u = Double(i) / 120
            return CGPoint(x: 66 + u * 474, y: y + 4 - 30 * sin(u * .pi))
        } }
        editor.poseStroke(through: arc(rows[2]))
        editor.poseStroke(through: arc(rows[3]), hold: 0.7)
        editor.select(.ink(.ball))
    }

    /// A loop by hand round the first two words of two rows, or a box
    /// dragged over them by a path that wanders.
    private static func lasso(_ editor: EditorViewModel, _ shape: LassoShape, lifting: Bool) {
        words(editor, rows: [180, 240, 300])
        editor.selectLasso()
        editor.setLassoShape(shape)
        switch shape {
        case .freehand:
            editor.poseStroke(through: loop(around: CGPoint(x: 185, y: 212), rx: 140, ry: 56, jitter: 4), lifting: lifting)
        case .rectangle:
            editor.poseStroke(through: line(from: CGPoint(x: 52, y: 160), to: CGPoint(x: 330, y: 276), steps: 50, wobble: 12), lifting: lifting)
        }
    }

    /// A path by hand through `corners`, `step` apart, wavering across
    /// itself by up to `waver` points.
    private static func path(_ corners: [CGPoint], step: Double = 3, waver: Double = 1.2) -> [CGPoint] {
        var points: [CGPoint] = []
        var along = 0.0
        for (a, b) in zip(corners, corners.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            let steps = max(1, Int(length / step))
            let (nx, ny) = (-(b.y - a.y) / length, (b.x - a.x) / length)
            for i in 0..<steps {
                let u = Double(i) / Double(steps)
                let w = waver * sin(along / 11)
                points.append(CGPoint(x: a.x + (b.x - a.x) * u + nx * w, y: a.y + (b.y - a.y) * u + ny * w))
                along += length / Double(steps)
            }
        }
        if let last = corners.last { points.append(last) }
        return points
    }

    /// A round shape by hand, run a little past its start.
    private static func round(_ centre: CGPoint, rx: Double, ry: Double, waver: Double = 1.5) -> [CGPoint] {
        stride(from: -0.3, through: 2 * .pi + 0.15, by: 0.035).map { (a: Double) -> CGPoint in
            let r = 1 + waver / max(rx, ry) * sin(a * 5)
            return CGPoint(x: centre.x + rx * r * cos(a), y: centre.y + ry * r * sin(a))
        }
    }

    /// Each shape twice with the ball pen: on the left as the hand drew it
    /// and lifted, on the right the same stroke held still at its end, which
    /// draw and hold makes the shape it was meant to be. The last row's
    /// scribble is held too, and stays a scribble.
    private static func drawAndHold(_ editor: EditorViewModel) {
        editor.select(.ink(.ball))
        editor.setWidth(.medium)
        for (x, hold) in [(60.0, 0.0), (330.0, 0.8)] {
            let arc = (0...70).map { i -> CGPoint in
                let u = Double(i) / 70
                return CGPoint(x: x + 210 * u, y: 175 - 42 * sin(u * .pi) + 1.2 * sin(u * 19))
            }
            // A scribble, back and forth over itself.
            let scribble = (0...220).map { i -> CGPoint in
                let u = Double(i) / 220
                return CGPoint(x: x + 70 + 70 * u + 28 * sin(u * 2 * .pi * 6), y: 718 + 16 * sin(u * 2 * .pi * 9 + 0.5))
            }
            let strokes = [
                path([CGPoint(x: x, y: 80), CGPoint(x: x + 210, y: 100)], waver: 1.8),
                arc,
                path([CGPoint(x: x + 20, y: 215), CGPoint(x: x + 60, y: 255), CGPoint(x: x + 190, y: 195)]),
                path([CGPoint(x: x + 105, y: 290), CGPoint(x: x + 195, y: 365), CGPoint(x: x + 15, y: 365), CGPoint(x: x + 103, y: 293)]),
                path([CGPoint(x: x + 10, y: 395), CGPoint(x: x + 200, y: 399), CGPoint(x: x + 198, y: 455), CGPoint(x: x + 8, y: 451), CGPoint(x: x + 11, y: 397)]),
                round(CGPoint(x: x + 105, y: 530), rx: 52, ry: 52),
                round(CGPoint(x: x + 105, y: 640), rx: 100, ry: 38),
                scribble,
            ]
            for stroke in strokes { editor.poseStroke(through: stroke, hold: hold) }
        }
    }

    /// The same writing three times: a t touched at the foot of its stem, a
    /// t touched at its crossbar's end, and a line touched in its middle, by
    /// nothing, by Standard and by Precision, each at the large size, 30
    /// points across.
    private static func bite(_ editor: EditorViewModel) {
        editor.select(.ink(.ball))
        editor.setWidth(.medium)
        let columns = [60.0, 250, 440]
        func t(at x: Double, _ y: Double) {
            editor.poseStroke(through: path([CGPoint(x: x + 30, y: y), CGPoint(x: x + 31, y: y + 50)], step: 2, waver: 0.5))
            editor.poseStroke(through: path([CGPoint(x: x + 10, y: y + 15), CGPoint(x: x + 60, y: y + 16)], step: 2, waver: 0.5))
        }
        for x in columns {
            t(at: x, 100)
            t(at: x, 220)
            editor.poseStroke(through: path([CGPoint(x: x, y: 360), CGPoint(x: x + 150, y: 360)], waver: 0.6))
        }
        for (x, mode) in [(columns[1], EraserMode.standard), (columns[2], .precision)] {
            editor.selectEraser(mode)
            editor.setWidth(.thick)
            for touch in [CGPoint(x: x + 31, y: 145), CGPoint(x: x + 58, y: 236), CGPoint(x: x + 75, y: 360)] {
                editor.poseStroke(through: [CGPoint(x: touch.x, y: touch.y - 1), CGPoint(x: touch.x, y: touch.y + 1)])
            }
        }
        editor.select(.ink(.ball))
    }

    private static func tap(_ editor: EditorViewModel, _ x: Double, _ y: Double) {
        editor.poseStroke(through: [CGPoint(x: x, y: y), CGPoint(x: x + 1, y: y)])
    }

    /// A house by hand whose corners don't meet, a sun, a cloud, two circles
    /// over each other, a ring, a word and a spiral, and their areas filled.
    private static func fills(_ editor: EditorViewModel) {
        editor.select(.ink(.ball))
        editor.setWidth(.thick)
        editor.setColor(.black)
        let house = [
            [CGPoint(x: 90, y: 230), CGPoint(x: 92, y: 372)], [CGPoint(x: 88, y: 376), CGPoint(x: 268, y: 373)], [CGPoint(x: 271, y: 378), CGPoint(x: 270, y: 233)],
            [CGPoint(x: 70, y: 232), CGPoint(x: 178, y: 140)], [CGPoint(x: 182, y: 143), CGPoint(x: 294, y: 230)], [CGPoint(x: 72, y: 236), CGPoint(x: 290, y: 236)],
            [CGPoint(x: 156, y: 372), CGPoint(x: 156, y: 300), CGPoint(x: 204, y: 299), CGPoint(x: 205, y: 374)],
            [CGPoint(x: 108, y: 262), CGPoint(x: 140, y: 262), CGPoint(x: 140, y: 288), CGPoint(x: 109, y: 289), CGPoint(x: 109, y: 265)],
        ]
        for wall in house { editor.poseStroke(through: path(wall)) }
        editor.poseStroke(through: round(CGPoint(x: 470, y: 130), rx: 38, ry: 38))
        editor.poseStroke(through: (0...240).map { i -> CGPoint in
            let a = Double(i) / 240 * 2 * .pi, r = 1 + 0.13 * abs(sin(a * 4))
            return CGPoint(x: 460 + 84 * r * cos(a), y: 262 + 36 * r * sin(a))
        })
        for x in [140.0, 210] { editor.poseStroke(through: round(CGPoint(x: x, y: 500), rx: 62, ry: 60)) }
        for r in [66.0, 34] { editor.poseStroke(through: round(CGPoint(x: 400, y: 500), rx: r, ry: r)) }
        editor.poseStroke(through: (0...300).map { i -> CGPoint in
            let a = Double(i) / 300 * 6 * .pi
            return CGPoint(x: 150 + (12 + 3.4 * a) * cos(a), y: 670 + (12 + 3.4 * a) * sin(a))
        })
        words(editor, rows: [672], from: 290)
        editor.selectBucket()
        let palette = Theme.slate.palette
        let taps: [(Double, Double, Int)] = [
            (230, 270, 3), (180, 200, 1), (180, 340, 2), (124, 275, 4), (470, 130, 3), (460, 262, 4),
            (110, 500, 1), (175, 500, 2), (240, 500, 3), (350, 500, 1), (400, 500, 3),
        ]
        for (x, y, color) in taps {
            editor.setColor(ToolColor(rgba: palette[color % palette.count]))
            tap(editor, x, y)
        }
    }

    /// Five questions and their answers on ruled paper, a strip over each
    /// answer, one of them lifted.
    private static func tape(_ editor: EditorViewModel) async {
        // macaron: one-off how far apart the paper's lines are, not a space in the app's own layout.
        await editor.setTemplate(PageTemplate(.lined, spacing: 24))
        try? await Task.sleep(for: .seconds(1))
        let rows = [136.0, 208, 280, 352, 424], from = [240.0, 150, 200, 280, 170], to = [420.0, 330, 470, 440, 300]
        for (n, y) in rows.enumerated() {
            editor.select(.ink(.ball))
            editor.setColor(.black)
            editor.poseStroke(through: scribble(at: CGPoint(x: 64, y: y), width: from[n] - 84, height: 14, turns: (from[n] - 84) / 9))
            editor.setColor(ToolColor(rgba: RGBA8(red: 0xD0, green: 0x3A, blue: 0x3A, alpha: 0xFF)))
            editor.poseStroke(through: scribble(at: CGPoint(x: from[n] + 8, y: y), width: to[n] - from[n] - 16, height: 14, turns: (to[n] - from[n]) / 10))
        }
        editor.selectTape()
        for (n, y) in rows.enumerated() {
            if n == 3 { editor.setColor(ToolColor(rgba: TapeLayer.colors[1])) }
            editor.poseStroke(through: line(from: CGPoint(x: from[n], y: y), to: CGPoint(x: to[n], y: y + 2)))
        }
        editor.setColor(ToolColor(rgba: TapeLayer.colors[0]))
        try? await Task.sleep(for: .seconds(1))
        tap(editor, 330, 136)
    }

    /// A chapter's notes with three sticky notes on them: one written on, one
    /// typed on and one folded up.
    private static func sticky(_ editor: EditorViewModel) async {
        editor.pose(words: [
            ("Chapter 5: the endomembrane system", 44, 60, 320, 18),
            ("Proteins bound for export are made on the rough ER,\nfolded inside it, and sent on in vesicles.\nThe Golgi receives them, trims their sugars\nand sorts each one to where it belongs.", 44, 100, 330, 13),
            ("Lysosomes hold enzymes that work best at\na low pH. A pump in the membrane keeps it\nthere by moving protons in.", 44, 440, 330, 13),
        ])
        editor.poseSticky(StickyNote.colors[0], x: 408, y: 44, turned: 0.045)
        editor.poseSticky(StickyNote.colors[1], x: 344, y: 312, turned: -0.02)
        let folded = editor.poseSticky(StickyNote.colors[0], x: 420, y: 625, words: "SNAREs: look these up")
        // The Pencil writes where the page's picture says a note is.
        try? await Task.sleep(for: .seconds(1))
        editor.select(.ink(.ball))
        editor.setColor(.black)
        for (x, y, width) in [(422.0, 74.0, 46.0), (420, 106, 124), (418, 130, 96), (364, 342, 110), (366, 372, 134), (368, 400, 122)] {
            editor.poseStroke(through: scribble(at: CGPoint(x: x, y: y), width: width, height: 13, turns: width / 9))
        }
        editor.poseFold(folded)
        try? await Task.sleep(for: .seconds(0.5))
    }

    /// A landscape of mountains with a sun, 900 by 1140, written on and
    /// selected.
    private static func photo(_ editor: EditorViewModel) async {
        let size = CGSize(width: 900, height: 1140)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            func shape(_ color: RGBA8, _ draw: (UIBezierPath) -> Void) {
                let path = UIBezierPath()
                draw(path)
                UIColor(color.color).setFill()
                path.fill()
            }
            shape(RGBA8(red: 0xCF, green: 0xE2, blue: 0xF3, alpha: 0xFF)) { $0.append(UIBezierPath(rect: CGRect(origin: .zero, size: size))) }
            shape(RGBA8(red: 0xFF, green: 0xE2, blue: 0x7A, alpha: 0xFF)) { $0.append(UIBezierPath(ovalIn: CGRect(x: 540, y: 174, width: 204, height: 204))) }
            shape(RGBA8(red: 0x7F, green: 0xA8, blue: 0xC9, alpha: 0xFF)) { path in
                path.move(to: CGPoint(x: 0, y: 750))
                for (x, y) in [(270.0, 390.0), (480, 678), (642, 510), (900, 810), (900, 1140), (0, 1140)] { path.addLine(to: CGPoint(x: x, y: y)) }
                path.close()
            }
            shape(RGBA8(red: 0x5E, green: 0x9A, blue: 0x79, alpha: 0xFF)) { path in
                path.move(to: CGPoint(x: 0, y: 930))
                path.addCurve(to: CGPoint(x: 900, y: 990), controlPoint1: CGPoint(x: 210, y: 810), controlPoint2: CGPoint(x: 570, y: 870))
                path.addLine(to: CGPoint(x: 900, y: 1140))
                path.addLine(to: CGPoint(x: 0, y: 1140))
                path.close()
            }
        }
        editor.pose(words: [("Field trip, day two", 44, 44, 320, 20)])
        await editor.importImage(picture)
        try? await Task.sleep(for: .seconds(1))
        editor.select(.ink(.ball))
        editor.poseStroke(through: scribble(at: CGPoint(x: 190, y: 220), width: 150, height: 18, turns: 14))
        editor.selectLasso()
        editor.tapForScreenshot(at: CGPoint(x: 306, y: 420))
        try? await Task.sleep(for: .seconds(1))
    }

    /// Two tables, a hand's writing in five cells of the straight one.
    private static func table(_ editor: EditorViewModel) async {
        editor.poseTable()
        try? await Task.sleep(for: .seconds(1))
        editor.select(.ink(.ball))
        editor.setColor(.black)
        for (x, y, width) in [(222.0, 206.0, 150.0), (222, 270, 120), (222, 334, 140), (412, 206, 90), (412, 270, 100)] {
            editor.poseStroke(through: scribble(at: CGPoint(x: x, y: y), width: width, height: 14, turns: width / 11))
        }
        try? await Task.sleep(for: .seconds(1))
    }

    /// A heart in three layers: its color seen through, its outline locked,
    /// and its labels, which are written on.
    private static func layers(_ editor: EditorViewModel) async {
        func name(_ name: String) { editor.plies?.writtenOn.map { editor.editPlies(.name($0, name)) } }
        editor.select(.ink(.brush))
        editor.setWidth(.thick)
        for (from, color) in [(150.0, RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF)), (310, RGBA8(red: 0xD0, green: 0x3A, blue: 0x3A, alpha: 0xFF))] {
            editor.setColor(ToolColor(rgba: color))
            for row in 0..<9 { editor.poseStroke(through: line(from: CGPoint(x: from, y: 300 + 16 * Double(row)), to: CGPoint(x: from + 130, y: 300 + 16 * Double(row)), wobble: 2)) }
        }
        name("Color")
        if let color = editor.plies?.writtenOn { editor.editPlies(.seeThrough(color, 40)) }
        editor.editPlies(.add)
        name("Outline")
        editor.select(.ink(.ball))
        editor.setColor(.black)
        editor.poseStroke(through: (0...240).map { i -> CGPoint in
            let a = Double(i) / 240 * 2 * .pi, s = sin(a)
            return CGPoint(x: 298 + 11 * 16 * s * s * s, y: 400 - 11 * (13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a)))
        })
        editor.poseStroke(through: line(from: CGPoint(x: 298, y: 345), to: CGPoint(x: 298, y: 560), wobble: 2))
        editor.editPlies(.add)
        name("Labels")
        if let outline = editor.plies?.all.dropLast().last { editor.editPlies(.lock(outline.id, true)) }
        for (x, y, width) in [(160.0, 340.0, 100.0), (330, 340, 100), (190, 430, 90), (320, 430, 90), (380, 210, 70)] {
            editor.poseStroke(through: scribble(at: CGPoint(x: x, y: y), width: width, height: 13, turns: width / 10))
        }
        try? await Task.sleep(for: .seconds(1))
    }

    /// Three things saved, and the panel open on them beside the page.
    private static func elements(_ editor: EditorViewModel, in workspace: Workspace) async {
        editor.select(.ink(.ball))
        editor.setColor(.black)
        for line in [[CGPoint(x: 100, y: 60), CGPoint(x: 100, y: 260), CGPoint(x: 330, y: 260)], [CGPoint(x: 92, y: 74), CGPoint(x: 100, y: 58), CGPoint(x: 108, y: 74)]] {
            editor.poseStroke(through: path(line))
        }
        if let axes = editor.poseElement() { await workspace.elements.save(axes, named: "Axes", assets: [:]) }
        editor.undo()
        editor.undo()
        editor.poseStroke(through: scribble(at: CGPoint(x: 80, y: 120), width: 170, height: 34, turns: 8))
        if let name = editor.poseElement() { await workspace.elements.save(name, named: "Signature", assets: [:]) }
        editor.undo()
        editor.poseShapes()
        if let chart = editor.poseElement() { await workspace.elements.save(chart, named: "Glycolysis", assets: [:]) }
        workspace.perform(.insert(.elements))
    }

    /// A loop by hand: an ellipse with a hand's waver, its ends a little apart.
    private static func loop(around centre: CGPoint, rx: Double, ry: Double, jitter: Double) -> [CGPoint] {
        stride(from: 0.0, through: 2 * .pi * 0.97, by: 0.04).map { (a: Double) -> CGPoint in
            let x: Double = centre.x + rx * cos(a) + jitter * sin(a * 7)
            let y: Double = centre.y + ry * sin(a) + jitter * 0.7 * cos(a * 5)
            return CGPoint(x: x, y: y)
        }
    }
}
#endif
