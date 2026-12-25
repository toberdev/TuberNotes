import CoreGraphics
import CoreImage
import CoreML
import Foundation

/// The input normalization and output head for Peelr's pinned BRIA RMBG-2 model.
/// The weights are a separate, optional local build input.
enum BriaBackgroundMask {
    private static let side = 1024
    private static let means: [Float] = [0.485, 0.456, 0.406]
    private static let deviations: [Float] = [0.229, 0.224, 0.225]

    static func predict(_ source: CGImage, with model: MLModel) throws -> CIImage {
        let side = Self.side
        guard let rgba = BackgroundMaskPixels.rgba(source, width: side, height: side)
        else { throw BackgroundRemoval.Fault.noForeground }
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float16)
        try input.withUnsafeMutableBufferPointer(ofType: Float16.self) { buffer, strides in
            for channel in 0..<3 {
                try Task.checkCancellation()
                let mean = means[channel], deviation = deviations[channel]
                for y in 0..<side {
                    let row = channel * strides[1] + y * strides[2]
                    for x in 0..<side {
                        let value = Float(rgba[(y * side + x) * 4 + channel]) / 255
                        buffer[row + x * strides[3]] = Float16((value - mean) / deviation)
                    }
                }
            }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["input": input])
        let result = try model.prediction(from: provider)
        guard let output = result.featureValue(for: "output_3")?.multiArrayValue,
              output.shape.map(\.intValue) == [1, 1, side, side]
        else { throw BackgroundRemoval.Fault.noForeground }
        try Task.checkCancellation()
        switch output.dataType {
        case .float16:
            return try output.withUnsafeBufferPointer(ofType: Float16.self) { buffer in
                try makeMask(strides: output.strides.map(\.intValue)) { Float(buffer[$0]) }
            }
        case .float32:
            return try output.withUnsafeBufferPointer(ofType: Float.self) { buffer in
                try makeMask(strides: output.strides.map(\.intValue)) { buffer[$0] }
            }
        default:
            throw BackgroundRemoval.Fault.noForeground
        }
    }

    private static func makeMask(strides: [Int], logit: (Int) -> Float) throws -> CIImage {
        var pixels = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            try Task.checkCancellation()
            for x in 0..<side {
                let value = logit(y * strides[2] + x * strides[3])
                guard value.isFinite else { throw BackgroundRemoval.Fault.noForeground }
                pixels[y * side + x] = UInt8(255 / (1 + exp(-value)))
            }
        }
        return try BackgroundMaskPixels.mask(pixels, width: side, height: side)
    }
}
