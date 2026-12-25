import CoreGraphics
import CoreImage
import CoreML
import Foundation
import ImageIO
import TNCore
import TNModel
import Vision

/// One worker for all previews and encodes. Its actor serializes model runs
/// even when someone changes the menu while a synchronous prediction is in flight.
package actor BackgroundRemoval {
    package static let shared = BackgroundRemoval()

    package enum Choice: String, CaseIterable, Codable, Sendable {
        case auto, bria, lightweight, slide, appleVision
    }

    package struct Settings: Codable, Equatable, Sendable {
        package static let toleranceRange: ClosedRange<Double> = 1...100
        private static let defaultTolerance: Double = 18
        package var tolerance = Self.defaultTolerance
        package var feather: Double = 1
        package var protectInterior = false

        package init() {}

        /// Signed inset as a fraction of the short edge for subject masks.
        fileprivate var subjectInset: Double {
            (tolerance - Self.defaultTolerance) * 0.04 / (Self.toleranceRange.upperBound - Self.toleranceRange.lowerBound)
        }
    }

    package struct Matte: Sendable, Identifiable {
        package let id = UUID()
        package let model: Choice
        fileprivate let data: Data

        fileprivate enum Data: Sendable {
            case mask(CIImage)
            case slide(SlideBackgroundMask)
        }
    }

    package struct Preview: Sendable {
        package let image: CGImage
        package let model: Choice
        fileprivate let mask: CIImage
        fileprivate let featherPerPixel: Double
    }

    package enum Fault: Error {
        case unreadableImage, imageTooLarge, noForeground, cannotEncode, briaNeedsMemory
    }

    private let context = CIContext(options: [.cacheIntermediates: false])
    // Bound the two full-size RGBA surfaces needed by Apply. Most photos
    // fit within this budget; larger images can be resized before use.
    private static let maximumPixels = 16_000_000

    package func original(_ data: Data, size: PixelSize) throws -> CGImage {
        try Task.checkCancellation()
        guard size.isValid else { throw Fault.unreadableImage }
        guard size.width * size.height <= Self.maximumPixels else { throw Fault.imageTooLarge }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else { throw Fault.unreadableImage }
        return image
    }

    package func preview(_ original: CGImage, using choice: Choice) async throws -> Preview {
        try render(original, matte: await matte(original, using: choice), settings: Settings())
    }

    package func matte(_ original: CGImage, using choice: Choice) async throws -> Matte {
        if choice == .slide {
            return Matte(model: .slide, data: .slide(try SlideBackgroundMask(original)))
        }
        let bria = await BriaModelStore.shared.installedURL()
        let canUseBria = bria != nil && MemoryHeadroom.available() >= 2_000_000_000
        if choice == .bria, !canUseBria { throw Fault.briaNeedsMemory }
        let automatic: [Choice]
        #if targetEnvironment(simulator)
        automatic = [.lightweight, .appleVision]
        #else
        automatic = canUseBria ? [.bria, .lightweight, .appleVision] : [.lightweight, .appleVision]
        #endif
        for model in choice == .auto ? automatic : [choice] {
            try Task.checkCancellation()
            do {
                let mask = try modelMask(for: original, using: model, bria: bria)
                try Task.checkCancellation()
                guard hasForegroundAndBackground(mask) else { throw Fault.noForeground }
                return Matte(model: model, data: .mask(mask))
            } catch {
                try Task.checkCancellation()
                // Auto can still produce a preview with the next model.
            }
        }
        throw Fault.noForeground
    }

    package func render(_ original: CGImage, matte: Matte, settings: Settings) throws -> Preview {
        try Task.checkCancellation()
        let mask: CIImage
        switch matte.data {
        case .mask(let modelMask):
            mask = adjustingSubjectMask(modelMask, for: original, inset: settings.subjectInset)
        case .slide(let slide):
            mask = try slide.mask(tolerance: settings.tolerance, protectInterior: settings.protectInterior)
        }
        guard hasForegroundAndBackground(mask) else { throw Fault.noForeground }
        let feather = settings.feather / Double(max(original.width, original.height))
        guard let image = cutout(original, using: mask, featherPerPixel: feather) else { throw Fault.noForeground }
        try Task.checkCancellation()
        return Preview(image: image, model: matte.model, mask: mask, featherPerPixel: feather)
    }

    package func encode(_ data: Data, size: PixelSize, using preview: Preview) throws -> Data {
        try Task.checkCancellation()
        guard size.isValid, size.width * size.height <= Self.maximumPixels else { throw Fault.imageTooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == size.width,
              properties[kCGImagePropertyPixelHeight] as? Int == size.height,
              let original = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              original.width == size.width, original.height == size.height
        else { throw Fault.unreadableImage }
        guard let image = cutout(original, using: preview.mask, featherPerPixel: preview.featherPerPixel),
              let heic = Renderer.encode(image, as: "public.heic" as CFString)
        else { throw Fault.cannotEncode }
        try Task.checkCancellation()
        return heic
    }

    private nonisolated static func bundledModel(_ name: String) -> URL? {
        Bundle(for: BackgroundRemoval.self).url(forResource: name, withExtension: "mlmodelc")
    }

    private func modelMask(for original: CGImage, using model: Choice, bria: URL?) throws -> CIImage {
        let pixels: CVPixelBuffer
        switch model {
        case .auto, .slide:
            TNPrecondition.fail("Only a learned model produces a subject mask")
        case .bria:
            guard let url = bria else { throw Fault.noForeground }
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuAndGPU
            let network = try MLModel(contentsOf: url, configuration: configuration)
            return try BriaBackgroundMask.predict(original, with: network)
        case .lightweight:
            guard let url = Self.bundledModel("U2NetPModel")
            else { throw Fault.noForeground }
            let network = try MLModel(contentsOf: url)
            guard let constraint = network.modelDescription.inputDescriptionsByName["in_0"]?.imageConstraint
            else { throw Fault.noForeground }
            let image = try MLFeatureValue(cgImage: original, constraint: constraint,
                                           options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue])
            let input = try MLDictionaryFeatureProvider(dictionary: ["in_0": image])
            guard let foreground = try network.prediction(from: input).featureValue(for: "out_p0")?.imageBufferValue
            else { throw Fault.noForeground }
            pixels = foreground
        case .appleVision:
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: original)
            try handler.perform([request])
            guard let foreground = request.results?.first, !foreground.allInstances.isEmpty else { throw Fault.noForeground }
            pixels = try foreground.generateScaledMaskForImage(forInstances: foreground.allInstances, from: handler)
        }
        return CIImage(cvPixelBuffer: pixels, options: [.colorSpace: NSNull()])
    }

    private func hasForegroundAndBackground(_ mask: CIImage) -> Bool {
        let extremes = mask.applyingFilter("CIAreaMinMaxRed", parameters: [kCIInputExtentKey: CIVector(cgRect: mask.extent)])
        var range = [UInt8](repeating: 0, count: 4)
        context.render(extremes, toBitmap: &range, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        return range[0] < range[1]
    }

    private func fittedMask(_ mask: CIImage, to bounds: CGRect) -> CIImage {
        mask.clampedToExtent().transformed(by: CGAffineTransform(
            scaleX: bounds.width / mask.extent.width, y: bounds.height / mask.extent.height
        ))
    }

    private func adjustingSubjectMask(_ mask: CIImage, for original: CGImage, inset: Double) -> CIImage {
        guard inset != 0 else { return mask }
        let bounds = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        let filter = inset > 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum"
        let radius = abs(inset) * min(bounds.width, bounds.height)
        // Fit first so a model's square mask moves equally in both axes of
        // a photo. Keep the adjusted mask for Apply, at the preview's scale.
        return fittedMask(mask, to: bounds)
            .applyingFilter(filter, parameters: [kCIInputRadiusKey: radius])
            .cropped(to: bounds)
    }

    private func cutout(_ original: CGImage, using mask: CIImage, featherPerPixel: Double) -> CGImage? {
        let image = CIImage(cgImage: original)
        let bounds = image.extent
        var scaledMask = fittedMask(mask, to: bounds)
        if featherPerPixel > 0 {
            scaledMask = scaledMask.applyingGaussianBlur(sigma: featherPerPixel * max(bounds.width, bounds.height))
        }
        // Blend over clear to multiply the mask with the source's own alpha.
        let result = image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.clear,
            kCIInputMaskImageKey: scaledMask,
        ])
        return context.createCGImage(result, from: bounds)
    }
}
