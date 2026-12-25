import CoreGraphics
import CoreImage
import Foundation

/// Color key for slides, logos and screenshots with a nearly uniform background.
struct SlideBackgroundMask: Sendable {
    private let width: Int
    private let height: Int
    private let distances: [Float]

    init(_ source: CGImage) throws {
        width = source.width
        height = source.height
        guard let pixels = BackgroundMaskPixels.rgba(source, width: width, height: height)
        else { throw BackgroundRemoval.Fault.noForeground }

        // Take the median in Lab space so a few marks touching the edge
        // do not choose the color for the whole image.
        let band = max(1, min(width, height) / 25)
        var border: [SIMD3<Float>] = []
        var colors: [SIMD3<Float>] = []
        colors.reserveCapacity(width * height)
        for y in 0..<height {
            try Task.checkCancellation()
            for x in 0..<width {
                let index = (y * width + x) * 4
                let color = Self.lab(pixels[index], pixels[index + 1], pixels[index + 2])
                colors.append(color)
                if (y < band || y >= height - band || x < band || x >= width - band), pixels[index + 3] == 255 {
                    border.append(color)
                }
            }
        }
        guard !border.isEmpty else { throw BackgroundRemoval.Fault.noForeground }
        let background = SIMD3<Float>(
            border.map(\.x).sorted()[border.count / 2],
            border.map(\.y).sorted()[border.count / 2],
            border.map(\.z).sorted()[border.count / 2]
        )
        distances = colors.map {
            let delta = $0 - background
            return sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z)
        }
    }

    func mask(tolerance: Double, protectInterior: Bool) throws -> CIImage {
        let half = max(2, Float(tolerance) / 2)
        let lower = max(0, Float(tolerance) - half)
        let span = Float(tolerance) + half - lower
        var alpha = distances.map { UInt8(255 * min(1, max(0, ($0 - lower) / span))) }
        if protectInterior { try protectEnclosedPixels(&alpha) }
        return try BackgroundMaskPixels.mask(alpha, width: width, height: height)
    }

    private func protectEnclosedPixels(_ alpha: inout [UInt8]) throws {
        var reachesEdge = [Bool](repeating: false, count: alpha.count)
        var pending: [Int] = []
        func visit(_ index: Int) {
            guard alpha[index] < 128, !reachesEdge[index] else { return }
            reachesEdge[index] = true
            pending.append(index)
        }
        for x in 0..<width {
            visit(x)
            visit((height - 1) * width + x)
        }
        for y in 0..<height {
            visit(y * width)
            visit(y * width + width - 1)
        }
        while let index = pending.popLast() {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            if index % width > 0 { visit(index - 1) }
            if index % width < width - 1 { visit(index + 1) }
            if index >= width { visit(index - width) }
            if index < alpha.count - width { visit(index + width) }
        }
        // Retain the original soft edge immediately beside the removed region.
        for index in alpha.indices where !reachesEdge[index] {
            let besideEdge = (index % width > 0 && reachesEdge[index - 1])
                || (index % width < width - 1 && reachesEdge[index + 1])
                || (index >= width && reachesEdge[index - width])
                || (index < alpha.count - width && reachesEdge[index + width])
            if !besideEdge { alpha[index] = 255 }
        }
    }

    private static let linearRGB: [Float] = (0...255).map {
        let c = Float($0) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func lab(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> SIMD3<Float> {
        let red = linearRGB[Int(r)], green = linearRGB[Int(g)], blue = linearRGB[Int(b)]
        func axis(_ t: Float) -> Float {
            t > 0.008856 ? pow(t, 1.0 / 3.0) : 7.787 * t + 16.0 / 116.0
        }
        let x = axis((0.4124 * red + 0.3576 * green + 0.1805 * blue) / 0.95047)
        let y = axis(0.2126 * red + 0.7152 * green + 0.0722 * blue)
        let z = axis((0.0193 * red + 0.1192 * green + 0.9505 * blue) / 1.08883)
        return SIMD3(116 * y - 16, 500 * (x - y), 200 * (y - z))
    }
}
