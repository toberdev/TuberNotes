import CoreGraphics
import Metal
import TNCore
import TNModel

/// A fill as the GPU takes it, on the page: the points of its rings, the
/// triangles that cross each ring's inside, and what an eraser cut from it.
///
/// It is drawn by the stencil: every triangle flips the samples under it, so
/// a sample is left set when it is inside an odd number of rings, whatever
/// shape they are and with nothing worked out here. The cut's capsules clear
/// theirs, and the color goes on what is left set, which it clears for the
/// next fill.
struct FillShape {
    let id: StrokeID
    let points: [SIMD2<Float>]
    /// Threes of indexes into `points`: a fan over each ring.
    let corners: [UInt32]
    let capsules: [CutCapsule]
    let color: RGBA8
    let bounds: CGRect

    init?(_ stroke: InkStroke, appearance: PageAppearance) {
        guard let area = stroke.drawn.area else { return nil }
        id = stroke.id
        color = appearance.draws(stroke.pen)
        bounds = stroke.bounds
        let affine = stroke.transform.affine
        let isMoved = stroke.transform != .identity
        let onPage = { (x: Float, y: Float) -> SIMD2<Float> in
            guard isMoved else { return SIMD2(x, y) }
            let p = CGPoint(x: Double(x), y: Double(y)).applying(affine)
            return SIMD2(Float(p.x), Float(p.y))
        }
        var points: [SIMD2<Float>] = [], corners: [UInt32] = []
        let count = area.rings.reduce(0) { $0 + $1.count }
        points.reserveCapacity(count)
        corners.reserveCapacity(count * 3)
        for ring in area.rings {
            let first = UInt32(points.count)
            points.append(contentsOf: ring.map { onPage($0.x, $0.y) })
            for i in 1..<UInt32(ring.count) - 1 { corners += [first, first + i, first + i + 1] }
        }
        self.points = points
        self.corners = corners
        let scale = isMoved ? Float(sqrt(abs(affine.a * affine.d - affine.b * affine.c))) : 1
        capsules = stroke.drawn.capsules.map { capsule in
            let a = onPage(capsule.ax, capsule.ay), b = onPage(capsule.bx, capsule.by)
            return CutCapsule(ax: a.x, ay: a.y, bx: b.x, by: b.y, r: capsule.r * scale)
        }
    }
}

/// `FillShape` in buffers of its own.
struct FillMesh {
    let id: StrokeID
    let points: any MTLBuffer
    let corners: any MTLBuffer
    let cornerCount: Int
    let capsules: (any MTLBuffer)?
    let capsuleCount: Int
    let color: SIMD4<Float>
    let bounds: CGRect

    init(_ shape: FillShape, device: any MTLDevice) {
        id = shape.id
        func buffer<Element: BitwiseCopyable>(_ list: [Element]) -> any MTLBuffer {
            guard let buffer = device.makeBuffer(bytes: list, length: list.count * MemoryLayout<Element>.stride, options: .storageModeShared) else {
                TNPrecondition.fail("could not keep a fill of \(shape.points.count) points")
            }
            return buffer
        }
        points = buffer(shape.points)
        corners = buffer(shape.corners)
        cornerCount = shape.corners.count
        capsules = shape.capsules.isEmpty ? nil : buffer(shape.capsules)
        capsuleCount = shape.capsules.count
        color = shape.color.premultiplied
        bounds = shape.bounds
    }
}

extension RGBA8 {
    var premultiplied: SIMD4<Float> {
        let a = Float(alpha) / 255
        return SIMD4(Float(red) / 255 * a, Float(green) / 255 * a, Float(blue) / 255 * a, a)
    }
}

/// `Cover` in `InkShaders`: the color laid on what a fill's rings left set.
/// While the fill lands, that is `color` within `radius` of `center` and
/// `under`, what was there, outside it.
struct FillCover {
    var rect: SIMD4<Float>
    var color: SIMD4<Float>
    var under: SIMD4<Float> = .zero
    var center: SIMD2<Float> = .zero
    /// Less than 0 for a fill that has landed.
    var radius: Float = -1
    /// How far the edge is spread, in page points like the rest.
    var softness: Float = 1
}

/// A fill spreading over its area from where it was tapped. Seconds and page
/// points.
struct FillLanding {
    let stroke: InkStroke
    let mesh: FillMesh
    /// The color it covers, when it is an old fill in a new one.
    let under: SIMD4<Float>
    let center: SIMD2<Float>
    /// From the tap to the farthest corner of the fill.
    let reach: Float
    /// Counted from its first frame, so that none of it is missed.
    private(set) var startedAt: Double?

    static let duration = 0.3

    init(_ stroke: InkStroke, mesh: FillMesh, under: SIMD4<Float>, from point: CGPoint) {
        self.stroke = stroke
        self.mesh = mesh
        self.under = under
        center = SIMD2(Float(point.x), Float(point.y))
        let box = mesh.bounds
        reach = Float(hypot(max(abs(box.minX - point.x), abs(box.maxX - point.x)), max(abs(box.minY - point.y), abs(box.maxY - point.y))))
    }

    mutating func start(at now: Double) {
        if startedAt == nil { startedAt = now }
    }

    func hasLanded(at now: Double) -> Bool { startedAt.map { now - $0 >= Self.duration } ?? false }

    /// Quick at first and slowing as it arrives: paint running out.
    func cover(at now: Double, zoom: Float) -> FillCover {
        let share = min(max((now - (startedAt ?? now)) / Self.duration, 0), 1)
        let eased = Float(1 - pow(1 - share, 3))
        let softness = Self.softness / max(zoom, 1e-6)
        return FillCover(
            rect: mesh.bounds.simd, color: mesh.color, under: under, center: center, radius: eased * (reach + softness), softness: softness
        )
    }

    /// Screen points.
    private static let softness: Float = 16
}

extension CGRect {
    var simd: SIMD4<Float> { SIMD4(Float(minX), Float(minY), Float(width), Float(height)) }
}

/// The pipelines and stencil states a fill is drawn with, in passes of their
/// own: no other pass has a stencil.
struct FillPipelines {
    static let stencilFormat = MTLPixelFormat.stencil8

    private let flip: any MTLRenderPipelineState
    private let cut: any MTLRenderPipelineState
    private let cover: any MTLRenderPipelineState
    private let flips: any MTLDepthStencilState
    private let clears: any MTLDepthStencilState
    private let paints: any MTLDepthStencilState
    private let samplePositions: [SIMD2<Float>]

    init(device: any MTLDevice, library: any MTLLibrary, samplePositions: [SIMD2<Float>]) {
        self.samplePositions = samplePositions
        func pipeline(_ vertex: String, _ fragment: String?, paints: Bool) -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
            descriptor.stencilAttachmentPixelFormat = Self.stencilFormat
            descriptor.rasterSampleCount = 4
            if let color = descriptor.colorAttachments[0] {
                color.pixelFormat = InkRenderer.pixelFormat
                color.writeMask = paints ? .all : []
                // Premultiplied "over".
                color.isBlendingEnabled = paints
                color.sourceRGBBlendFactor = .one
                color.destinationRGBBlendFactor = .oneMinusSourceAlpha
                color.sourceAlphaBlendFactor = .one
                color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                TNPrecondition.fail("fill pipeline \(vertex): \(error)")
            }
        }
        func state(_ operation: MTLStencilOperation, where compare: MTLCompareFunction = .always) -> any MTLDepthStencilState {
            let stencil = MTLStencilDescriptor()
            stencil.stencilCompareFunction = compare
            stencil.depthStencilPassOperation = operation
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.frontFaceStencil = stencil
            descriptor.backFaceStencil = stencil
            guard let state = device.makeDepthStencilState(descriptor: descriptor) else {
                TNPrecondition.fail("could not make a fill's stencil state")
            }
            return state
        }
        flip = pipeline("fillVertex", nil, paints: false)
        cut = pipeline("fillCutVertex", "fillCutFragment", paints: false)
        cover = pipeline("fillCoverVertex", "fillCoverFragment", paints: true)
        flips = state(.invert)
        clears = state(.zero)
        // Against the reference, which is 0.
        paints = state(.zero, where: .notEqual)
    }

    /// Draws one fill where `move` has it. The encoder's scissor is the
    /// page's.
    func draw(_ fill: FillMesh, cover landing: FillCover? = nil, viewport: Viewport, move: InkMove, _ encoder: any MTLRenderCommandEncoder) {
        var viewport = viewport, move = move
        var paint = landing ?? FillCover(rect: fill.bounds.simd, color: fill.color)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setVertexBytes(&move, length: MemoryLayout<InkMove>.stride, index: 2)
        encoder.setRenderPipelineState(flip)
        encoder.setDepthStencilState(flips)
        encoder.setVertexBuffer(fill.points, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: fill.cornerCount, indexType: .uint32, indexBuffer: fill.corners, indexBufferOffset: 0)
        if let capsules = fill.capsules {
            encoder.setRenderPipelineState(cut)
            encoder.setDepthStencilState(clears)
            encoder.setVertexBuffer(capsules, offset: 0, index: 0)
            encoder.setFragmentBytes(samplePositions, length: MemoryLayout<SIMD2<Float>>.stride * 4, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: fill.capsuleCount)
        }
        encoder.setRenderPipelineState(cover)
        encoder.setDepthStencilState(paints)
        encoder.setVertexBytes(&paint, length: MemoryLayout<FillCover>.stride, index: 0)
        encoder.setFragmentBytes(&paint, length: MemoryLayout<FillCover>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
}
