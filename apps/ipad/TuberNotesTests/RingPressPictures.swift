import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// Pictures of a press on a landed loop, for a person to look at: the loop
/// partway into the lasso and once it is the lasso, at the fitted zoom and
/// at twice it, on a light page and a dark one. Written only when
/// `TN_PICTURES` names a folder (`TEST_RUNNER_TN_PICTURES` to xcodebuild);
/// they are evidence for the maintainer's eye, not a check.
@Suite("Pictures: a press on a loop", .enabled(if: ProcessInfo.processInfo.environment["TN_PICTURES"] != nil))
@MainActor
final class RingPressPictures: HostingSuite {
    @Test("A press on a ring, partway and done, at the fit and at twice it, light and dark")
    func pictures() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["TN_PICTURES"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for appearance in [PageAppearance.light, .dark] {
            for factor in [1.0, 2.0] {
                let reporter = RecordingReporter()
                let runtime = hosted(reporter)
                defer { _ = runtime.retireAll() }
                let tool = CanvasTool.pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true, selectsByPress: true))
                runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: appearance))
                let pages = descriptors(1)
                runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
                installBlank(pages[0].id, on: runtime)
                let canvas = try #require(runtime.canvases[pages[0].id])
                var ink = Ink(strokes: [40.0, 60, 200].map { y in
                    InkStroke.drawn(testPen, through: stride(from: 140.0, through: 220, by: 10).map { CGPoint(x: $0, y: y) })
                })
                ink.strokes.append(InkStroke.drawn(testPen, through: (0...80).map { i -> CGPoint in
                    let a = Double(i) / 80 * 1.05 * 2 * .pi
                    return CGPoint(x: 180 + 75 * cos(a), y: 50 + 42 * sin(a))
                }))
                runtime.restoreInk(on: pages[0].id, ink, seq: InkSeq(2))
                runtime.view.layoutIfNeeded()
                canvas.view.layoutIfNeeded()
                canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale * factor, animated: false)
                var around = canvas.pageView.convert(CGRect(x: 90, y: 0, width: 180, height: 100), to: canvas.scrollView)
                canvas.scrollView.scrollRectToVisible(around.insetBy(dx: -20, dy: -20), animated: false)
                canvas.scrollView.layoutIfNeeded()
                around = canvas.pageView.convert(CGRect(x: 90, y: 0, width: 180, height: 100), to: canvas.scrollView).insetBy(dx: -16, dy: -16)
                let press = CGPoint(x: 255, y: 50)
                penDown(on: canvas, at: press)
                let name = "\(appearance == .light ? "light" : "dark")-\(factor == 1 ? "fit" : "2x")"
                var t = 0.0
                for (moment, until) in [("partway", RingPress.waits + RingPress.turns / 2), ("done", 1.0)] {
                    while t < until {
                        t += 0.05
                        canvas.toolMoved([penSample(press, t: t)])
                    }
                    // On the screen's clock: the line goes round in real
                    // time, and the page draws its ink on the next frame.
                    RunLoop.main.run(until: Date().addingTimeInterval(moment == "partway" ? RingPress.turns / 2 : 0.15))
                    try picture(of: canvas, around: around).write(to: folder.appendingPathComponent("\(name)-\(moment).png"))
                }
                canvas.toolCancelled()
            }
        }
    }

    @Test("A hexagon of six held lines in the fountain pen, each landing 15 points off the last on the glass, at the fit and at twice it")
    func hexagon() throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["TN_PICTURES"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fountain = InkEngine.defaults(.fountain, color: RGBA8(red: 0x18, green: 0x30, blue: 0x4A, alpha: 0xFF)).width(mm: 0.7)
        for factor in [1.0, 2.0] {
            let reporter = RecordingReporter()
            let runtime = hosted(reporter)
            defer { _ = runtime.retireAll(); withExtendedLifetime(reporter) {} }
            runtime.apply(CanvasEnvironment(tool: .pen(fountain, hold: PenHold(seconds: 0.5)), theme: .macaron, appearance: .light))
            let pages = descriptors(1)
            runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
            installBlank(pages[0].id, on: runtime)
            let canvas = try #require(runtime.canvases[pages[0].id])
            runtime.view.layoutIfNeeded()
            canvas.view.layoutIfNeeded()
            canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale * factor, animated: false)
            let box = CGRect(x: 160, y: 260, width: 280, height: 280)
            canvas.scrollView.scrollRectToVisible(canvas.pageView.convert(box, to: canvas.scrollView), animated: false)
            canvas.scrollView.layoutIfNeeded()
            // Each line lands 15 points off the last on the glass.
            drawHeldHexagon(on: canvas, miss: 15 / Double(canvas.scrollView.zoomScale))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let around = canvas.pageView.convert(box, to: canvas.scrollView)
            try picture(of: canvas, around: around).write(to: folder.appendingPathComponent("hexagon-\(factor == 1 ? "fit" : "2x").png"))
        }
    }

    /// The part of the screen round the loop, as the glass shows it.
    private func picture(of canvas: PageCanvasController, around: CGRect) throws -> Data {
        let window = try #require(canvas.view.window)
        let crop = canvas.scrollView.convert(around, to: window).intersection(window.bounds)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: crop, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try #require(image.pngData())
    }
}
