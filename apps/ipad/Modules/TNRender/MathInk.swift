import CoreGraphics
import Foundation
import TNModel

extension MathSetting {
    /// The formula as ink in the place of handwriting that covers `writing`:
    /// one fill, so it is one thing to pick up, recolor or erase, and is as
    /// sharp at any zoom, in print and in a PDF as type is. About as large as
    /// the writing, and all of it on `page`. Nil past what a stroke may hold.
    package func written(over writing: CGRect, on page: CGRect, color: RGBA8, created: Int64) -> InkStroke? {
        let room = page.insetBy(dx: min(4, page.width / 8), dy: min(4, page.height / 8))
        guard writing.height > 0 || writing.width > 0, room.width > 0, room.height > 0 else { return nil }
        // Letters by hand stand farther apart than type.
        var em = min(writing.height / size.height, 1.25 * writing.width / size.width)
        em = min(max(em, Self.sizes.lowerBound), Self.sizes.upperBound, room.width / size.width, room.height / size.height)
        let width = size.width * em, height = size.height * em
        let origin = CGPoint(
            x: min(max(writing.minX, room.minX), room.maxX - width), y: min(max(writing.midY - height / 2, room.minY), room.maxY - height)
        )
        let rings = rings(at: origin, size: em)
        guard !rings.isEmpty else { return nil }
        var outline: [StrokeSample] = []
        let units = StrokeSample.positionUnits, most = Double(Int32.max) / units
        for (n, ring) in rings.enumerated() {
            for point in ring {
                guard abs(point.x) < most, abs(point.y) < most else { return nil }
                outline.append(StrokeSample(t: UInt32(n), x: Int32((point.x * units).rounded()), y: Int32((point.y * units).rounded()), force: 0, altitude: 0, azimuth: 0, roll: 0))
            }
        }
        return .fill(color, outline: outline, created: created)
    }

    /// What an em of it may be, in points.
    private static let sizes = 8.0...120
}

extension MathMarkup {
    /// The LaTeX in an answer: without the dollar signs, the brackets or the
    /// code fence it may come in.
    package static func source(in answer: String) -> String {
        var source = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.hasPrefix("```") {
            source = source.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("```") }.joined(separator: "\n")
        }
        for (open, close) in [("$$", "$$"), ("$", "$"), ("\\[", "\\]"), ("\\(", "\\)")] {
            source = source.trimmingCharacters(in: .whitespacesAndNewlines)
            if source.hasPrefix(open), source.hasSuffix(close), source.count > open.count + close.count {
                source = String(source.dropFirst(open.count).dropLast(close.count))
            }
        }
        return source.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
