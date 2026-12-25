import CoreGraphics
import Foundation
import Testing
@testable import TNModel
@testable import TNRender

/// A formula from its LaTeX to an outline: what is read, what is refused, and
/// where its parts stand.
@Suite("Formulas set in type")
struct MathSettingTests {
    private static let formulas = [
        "x^2+3x-4=0", "x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}", "\\int_{0}^{1}x^2\\,dx", "\\sum_{n=1}^{\\infty}\\frac{1}{n^2}", "\\lim_{x\\to0}\\frac{\\sin x}{x}=1",
        "e^{i\\pi}+1=0", "\\begin{pmatrix}1&2\\\\3&4\\end{pmatrix}", "f(x)=\\begin{cases}x&x>0\\\\-x&\\text{otherwise}\\end{cases}", "\\sqrt[3]{8}=2", "|x-3|<5",
        "\\begin{aligned}2x+3&=7\\\\x&=2\\end{aligned}", "2x+3=7\\\\x=2", "\\vec{F}=m\\vec{a}", "\\left(\\frac{a}{b}\\right)^{n+1}", "f'(x)", "\\binom{n}{k}", "$y=mx+b$", "\\[a\\leq b\\]",
        "\\text{面积}=\\pi r^2", "\\mathbb{R}", "\\not\\in", "\\Delta G=-RT\\ln K",
    ]

    private func set(_ latex: String) throws -> MathSetting { try #require(MathSetting(try MathMarkup(latex)), "\(latex)") }

    @Test("What notes are written in is set, and its outline is one a page can hold", arguments: formulas)
    func sets(latex: String) throws {
        let setting = try set(latex)
        let writing = CGRect(x: 100, y: 200, width: 180, height: 60)
        let page = PageGeometry.letter.rect
        let ink = try #require(setting.written(over: writing, on: page, color: .black, created: 5))
        #expect(ink.isFill && ink.isVisible && page.contains(ink.bounds) && ink.created == 5)
        #expect(ink.samples.count < 6_000, "\(ink.samples.count)")
        // Inside an odd number of rings is where the type is: no part of it
        // lies over another and cancels it.
        let em = 40.0, size = (Int(setting.size.width * em) + 2, Int(setting.size.height * em) + 2)
        func shares(_ path: CGPath, _ rule: CGPathFillRule) throws -> Double {
            var pixels = [UInt8](repeating: 0, count: size.0 * size.1)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try #require(CGContext(data: bytes.baseAddress, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: size.0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
                context.setFillColor(gray: 1, alpha: 1)
                context.addPath(path)
                context.fillPath(using: rule)
            }
            return pixels.reduce(0) { $0 + Double($1) } / 255
        }
        var scale = CGAffineTransform(scaleX: em, y: em)
        let rings = CGMutablePath()
        for ring in setting.rings(at: .zero, size: em) { rings.addLines(between: ring); rings.closeSubpath() }
        let type = try shares(try #require(setting.outline.copy(using: &scale)), .winding), made = try shares(rings, .evenOdd)
        #expect(type > 0 && abs(made - type) < 0.01 * type, "\(latex): \(made) for \(type)")
    }

    @Test("What does not read says what is wrong, and nothing from a model can stop the app", arguments: [
        ("\\frac{1}{", "“{”"), ("x^2^3", "“^”"), ("\\left(x", "\\left"), ("x}", "“}”"), ("\\begin{tikzpicture}", "tikzpicture"), ("\\input{file}", "input"),
        ("", "empty"), ("  $ $ ", "empty"), ("x\\", "backslash"), ("\\begin{matrix}1", "\\end"), ("a_", "stops"), ("\\sqrt[3", "“]”"),
        (String(repeating: "{", count: 500) + "x" + String(repeating: "}", count: 500), "deep"), (String(repeating: "x", count: 3_000), "longer"),
    ])
    func faults(latex: String, says: String) {
        do {
            _ = try MathMarkup(latex)
            Issue.record("\(latex.prefix(40)) was read")
        } catch { #expect(error.reason.contains(says), "\(error.reason)") }
    }

    @Test("Any mess of LaTeX is read or refused")
    func messes() {
        let parts = ["\\frac", "{", "}", "^", "_", "x", "\\left(", "\\right)", "\\sqrt", "[", "]", "&", "\\\\", "\\begin{matrix}", "\\end{matrix}", "\\sum", "'", " ", "\\hat", "\\text{a b}", "é", "🙂", "|"]
        var state: UInt64 = 7
        for _ in 0..<3_000 {
            var latex = ""
            for _ in 0..<9 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                latex += parts[Int(state >> 33) % parts.count]
            }
            if let markup = try? MathMarkup(latex) { _ = MathSetting(markup) }
        }
    }

    @Test("Powers are up and small, halves over and under a bar, limits over and under a sum, and fences and roots as tall as what is in them")
    func places() throws {
        let x = try set("x").size, power = try set("x^2").size, both = try set("x_1^2").size
        #expect(power.height > 1.3 * x.height && power.width < 2.2 * x.width && both.height > power.height)
        let half = try set("\\frac{x}{x}").size
        #expect(half.height > 2.5 * x.height && half.width < 2 * x.width)
        let sum = try set("\\sum_{n=1}^{9}"), alone = try set("\\sum"), beside = try set("x\\int_0^1"), integral = try set("x\\int")
        #expect(sum.size.height > 1.5 * alone.size.height && sum.size.width < 1.5 * alone.size.width)
        #expect(beside.size.width > integral.size.width)
        for tall in ["\\frac{\\frac{a}{b}}{\\frac{c}{d}}", "\\begin{matrix}1\\\\2\\\\3\\\\4\\\\5\\\\6\\end{matrix}"] {
            let inside = try set(tall).size.height
            #expect(try set("\\left(\(tall)\\right)").size.height > 0.88 * inside)
            #expect(try set("\\sqrt{\(tall)}").size.height > inside)
        }
        #expect(try set("\\begin{matrix}1&2\\\\3&4\\end{matrix}").size.height > 2 * set("1").size.height)
        // A minus on its own is a sign, and between two things has room.
        #expect(try set("a-b").size.width > set("a").size.width + set("-b").size.width)
    }

    @Test("It goes in the writing's place, never off the page and never too small or large to be type")
    func inPlace() throws {
        let setting = try set("x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}"), page = PageGeometry.letter.rect
        for writing in [CGRect(x: 100, y: 200, width: 240, height: 70), CGRect(x: 560, y: 760, width: 40, height: 30), CGRect(x: 0, y: 0, width: 612, height: 792), CGRect(x: 300, y: 300, width: 2, height: 1)] {
            let ink = try #require(setting.written(over: writing, on: page, color: .black, created: 1))
            #expect(page.contains(ink.bounds) && ink.bounds.height > 8 && ink.bounds.height < 400, "\(ink.bounds) for \(writing)")
        }
        let ink = try #require(setting.written(over: CGRect(x: 100, y: 200, width: 240, height: 70), on: page, color: .black, created: 1))
        #expect(abs(ink.bounds.midY - 235) < 1 && abs(ink.bounds.minX - 100) < 1)
    }

    @Test("LaTeX comes out of whatever an answer wraps it in")
    func answers() {
        for answer in ["x^2", "$x^2$", "$$x^2$$", "\\[x^2\\]", "\\( x^2 \\)", "```latex\nx^2\n```", "```\n$$\nx^2\n$$\n```", " x^2\n"] {
            #expect(MathMarkup.source(in: answer) == "x^2", "\(answer)")
        }
        #expect(MathMarkup.source(in: "$") == "$" && MathMarkup.source(in: "").isEmpty)
    }
}
