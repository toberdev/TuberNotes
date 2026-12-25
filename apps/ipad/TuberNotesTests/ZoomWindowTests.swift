import Foundation
import Testing
@testable import TNCanvas
@testable import TNCore
@testable import TNModel
import UIKit

/// The zoom window (`Docs/Contract.md`, *The zoom window shows a part of the
/// page enlarged*): where it goes along a page as arithmetic, and the window
/// over a hosted runtime, driven through the entry points a finger and the
/// Pencil have.
@Suite("The zoom window's way along a page")
struct ZoomPaperTests {
    private let content = CGSize(width: 1162, height: 296)
    private let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    private func paper(_ lines: WritingLines? = WritingLines(first: 80, spacing: 24, left: 60, right: 580), rtl: Bool = false, board: Bool = false) -> ZoomPaper {
        ZoomPaper(page: letter, isBoard: board, lines: lines, isRightToLeft: rtl, content: content, deepest: 10)
    }

    private func start(_ paper: ZoomPaper) -> ZoomFrame { paper.opening(on: letter, ink: [], width: paper.width(at: 1)) }

    /// How far the line the frame is written along is from one of the page's.
    private func off(_ frame: ZoomFrame, _ lines: WritingLines) -> CGFloat {
        let at = (frame.rect.minY + frame.rect.height * ZoomPaper.lineAt - lines.first) / lines.spacing
        return abs(at - at.rounded()) * lines.spacing
    }

    @Test("It opens a line and a half tall, at the start of the first line, in the window's own shape", arguments: [false, true])
    func opens(_ rtl: Bool) throws {
        let paper = paper(rtl: rtl), lines = try #require(paper.lines), frame = start(paper)
        #expect(abs(frame.rect.height - 24 * 1.55) < 0.01)
        #expect(abs(frame.rect.width / frame.rect.height - content.width / content.height) < 0.01)
        #expect(off(frame, lines) < 0.01)
        #expect(rtl ? frame.rect.maxX == 580 : frame.rect.minX == 60)
        #expect(frame.lineStart == (rtl ? 580 : 60))
        #expect(letter.contains(frame.rect))
    }

    @Test("Over writing it opens just past the last word, on its line, and the next line starts where that one did", arguments: [false, true])
    func opensAfterTheLastWord(_ rtl: Bool) throws {
        let paper = paper(rtl: rtl), lines = try #require(paper.lines)
        // Three words on the third line, the last nearest its end.
        let foot = 80 + 24.0 * 3
        let words = [100.0, 160, 220].map { CGRect(x: $0, y: foot - 10, width: 40, height: 11) }
        let ink = rtl ? words.map { CGRect(x: 612 - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) } : words
        let frame = paper.opening(on: letter, ink: ink, width: paper.width(at: 1)), last = try #require(ink.last)
        #expect(off(frame, lines) < 0.01)
        #expect(abs(frame.rect.minY + frame.rect.height * ZoomPaper.lineAt - foot) < 0.01)
        // The end of the last word in sight, and most of the window clear.
        #expect(frame.rect.intersects(last))
        #expect(rtl ? last.minX > frame.rect.midX : last.maxX < frame.rect.midX)
        let begun = rtl ? ink[0].maxX : ink[0].minX
        #expect(abs(frame.lineStart - begun) < 8)
        let next = try #require(paper.nextLine(from: frame))
        #expect(abs(paper.leading(next.rect) - begun) < 8)
        #expect(abs(next.rect.minY - frame.rect.minY - 24) < 0.01)
    }

    @Test("It goes along a line keeping what was in the shade in sight, to the end of the line, and then to the next where this one began", arguments: [false, true])
    func alongAndDown(_ rtl: Bool) throws {
        let paper = paper(rtl: rtl), lines = try #require(paper.lines)
        var frame = start(paper), steps = 0
        let first = frame
        while true {
            let next = try #require(paper.onward(from: frame))
            guard next.rect.minY == frame.rect.minY else {
                #expect(next.rect.minY - frame.rect.minY == 24)
                #expect(paper.leading(next.rect) == paper.leading(first.rect))
                #expect(off(next, lines) < 0.01)
                break
            }
            let moved = abs(next.rect.minX - frame.rect.minX)
            #expect(moved <= frame.rect.width * 0.75 + 0.01)
            #expect(rtl ? next.rect.minX < frame.rect.minX : next.rect.minX > frame.rect.minX)
            #expect(rtl ? next.rect.minX >= 60 - 0.01 : next.rect.maxX <= 580 + 0.01, "no further than the line goes")
            frame = next
            steps += 1
            try #require(steps < 20)
        }
        #expect(steps >= 3)
        // And back to where the line began, no further than the page.
        while let back = paper.back(from: frame) {
            frame = back
            try #require(letter.insetBy(dx: -0.01, dy: -0.01).contains(back.rect))
            if paper.leading(back.rect) == paper.leading(first.rect) { break }
        }
        #expect(paper.leading(frame.rect) == paper.leading(first.rect))
    }

    @Test("Down goes one line at a time to the page's last and no further, with the frame on the page")
    func theLastLine() throws {
        for lines in [WritingLines(first: 80, spacing: 24, left: 60, right: 580), WritingLines(first: 20, spacing: 14, left: 0, right: 612)] {
            let paper = paper(lines)
            var frame = start(paper), count = 1
            while let next = paper.nextLine(from: frame) {
                #expect(next.rect.minY > frame.rect.minY)
                #expect(letter.insetBy(dx: -0.01, dy: -0.01).contains(next.rect))
                frame = next
                count += 1
                try #require(count < 100)
            }
            #expect(count >= Int((792 - lines.first) / lines.spacing) - 1, "\(count) lines")
        }
    }

    @Test("A page with no lines, and a board, go on and down by the frame", arguments: [false, true])
    func withoutLines(_ board: Bool) throws {
        let paper = paper(nil, board: board), frame = start(paper)
        let next = try #require(paper.onward(from: frame))
        #expect(abs(next.rect.minX - frame.rect.minX - frame.rect.width * 0.75) < 0.01)
        let down = try #require(paper.nextLine(from: next))
        #expect(down.rect.minX == frame.rect.minX)
        #expect(abs(down.rect.minY - frame.rect.minY - frame.rect.height * ZoomPaper.stride) < 0.01)
    }

    @Test("A frame of several lines goes down one of them, so the next is where the last was")
    func tallFrame() throws {
        let paper = paper(), frame = paper.settled(paper.resized(start(paper), to: 400))
        #expect(frame.rect.height > 24 * 4)
        let next = try #require(paper.nextLine(from: frame))
        #expect(abs(next.rect.minY - frame.rect.minY - 24) < 0.01)
    }

    @Test("Sized or slid any way at all, it stays on the page, in shape, and between its least and its most")
    func anyWay() {
        for rtl in [false, true] {
            let paper = paper(rtl: rtl)
            var random = ZoomDice(state: 7)
            var frame = start(paper)
            for _ in 0..<500 {
                switch Int.random(in: 0..<4, using: &random) {
                case 0: frame = paper.kept(frame.rect.offsetBy(dx: .random(in: -900...900, using: &random), dy: .random(in: -900...900, using: &random)))
                case 1: frame = paper.resized(frame, to: .random(in: -100...2000, using: &random))
                case 2: frame = paper.scaled(frame, by: .random(in: 0.2...4, using: &random), about: CGPoint(x: frame.rect.midX, y: frame.rect.midY))
                default: frame = paper.settled(frame)
                }
                #expect(letter.insetBy(dx: -0.01, dy: -0.01).contains(frame.rect))
                #expect(paper.widths.contains(min(max(frame.rect.width, paper.widths.lowerBound), paper.widths.upperBound)))
                #expect(abs(frame.rect.width / frame.rect.height - content.width / content.height) < 0.01)
                #expect(frame.rect.width >= paper.widths.lowerBound - 0.01 && frame.rect.width <= paper.widths.upperBound + 0.01)
            }
        }
    }

    @Test("Let go a little off a line it goes onto it, and between two it stays")
    func settles() throws {
        let paper = paper(), lines = try #require(paper.lines), frame = start(paper)
        let near = paper.settled(paper.kept(frame.rect.offsetBy(dx: 30, dy: 5)))
        #expect(off(near, lines) < 0.01)
        #expect(near.rect.minX == frame.rect.minX + 30)
        let between = paper.kept(frame.rect.offsetBy(dx: 0, dy: 12))
        #expect(paper.settled(between) == between)
    }

    @Test("Only ink that reaches the shaded end is in it", arguments: [false, true])
    func shade(_ rtl: Bool) {
        let paper = paper(rtl: rtl), frame = start(paper).rect, whole = ZoomFrame(rect: frame, lineStart: 0)
        func bit(_ share: CGFloat) -> CGRect {
            let x = rtl ? frame.maxX - frame.width * share : frame.minX + frame.width * share
            return CGRect(x: x - 1, y: frame.midY, width: 2, height: 4)
        }
        #expect(paper.isShaded(bit(0.9), in: whole))
        #expect(paper.isShaded(bit(0.8), in: whole))
        #expect(!paper.isShaded(bit(0.7), in: whole))
        #expect(!paper.isShaded(bit(0.1), in: whole))
        #expect(!paper.isShaded(bit(0.9).offsetBy(dx: 0, dy: 200), in: whole), "on another line")
    }

    @Test("Ruled, squared and dotted paper has lines, turned over too; blank paper, staves and a page on its side have none")
    func linesOfPapers() throws {
        let letter = PageGeometry.letter
        let lined = try #require(Paper.drawn(.lined).writingLines(on: letter))
        #expect(lined.spacing > 10 && lined.first > 0 && lined.left < lined.right)
        #expect(Paper.drawn(.blank).writingLines(on: letter) == nil)
        let over = try #require(Paper.drawn(.lined).writingLines(on: letter.rotated(by: .half)))
        #expect(over.spacing == lined.spacing)
        // The same lines, from the other end.
        let from = (letter.height - over.first - lined.first) / lined.spacing
        #expect(abs(from - from.rounded()) < 0.001)
        #expect(abs(over.left - (letter.width - lined.right)) < 0.001)
        #expect(Paper.drawn(.lined).writingLines(on: letter.rotated(by: .clockwise)) == nil)
    }

    @Test("It stands along the foot, never over more than half the window, and not at all in one too small")
    func place() throws {
        let drawn = try #require(ZoomWindowPlace.rect(in: CGSize(width: 1194, height: 834), left: 16, right: 16, margin: 16))
        #expect(drawn == CGRect(x: 16, y: 470, width: 1162, height: 348))
        for size in [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834), CGSize(width: 320, height: 1000), CGSize(width: 600, height: 420), CGSize(width: 1366, height: 1024)] {
            let place = try #require(ZoomWindowPlace.rect(in: size, left: 16, right: 16, margin: 20))
            #expect(place.minX == 16 && place.maxX == size.width - 16 && place.maxY == size.height - 20)
            #expect(place.minY > size.height / 2)
        }
        #expect(ZoomWindowPlace.rect(in: CGSize(width: 1000, height: 200), left: 16, right: 16, margin: 16) == nil)
        #expect(ZoomWindowPlace.rect(in: CGSize(width: 220, height: 900), left: 16, right: 16, margin: 16) == nil)
    }
}

struct ZoomDice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
