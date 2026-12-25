import MetalKit
import SwiftUI

/// The short lift from the notebook into the cutout preview. The still
/// image takes over at the destination, so the mesh does no work there.
struct CutoutFlight<Still: View>: View, Animatable {
    let image: CGImage
    let from: CGAffineTransform
    let to: CGRect
    let viewport: CGSize
    let returning: Bool
    nonisolated var progress: Double
    @ViewBuilder let still: () -> Still

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        ZStack {
            still().opacity(progress >= 1 ? 1 : 0)
            if progress < 1 {
                Group {
                    if let pipeline = FlightRenderer.pipeline {
                        Surface(image: image, from: from, to: to, viewport: viewport, progress: progress, pipeline: pipeline)
                    } else {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: to.width, height: to.height)
                            .position(x: to.width / 2, y: to.height / 2)
                            .transformEffect(interpolated)
                    }
                }
                // Let the canvas take over at its own ink depth as the
                // returning image meets the installed composite.
                .opacity(returning ? min(1, progress * 4) : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var interpolated: CGAffineTransform {
        let p = CGFloat(progress)
        let q = 1 - p
        return CGAffineTransform(a: q * from.a / to.width + p, b: q * from.b / to.width,
                                 c: q * from.c / to.height, d: q * from.d / to.height + p,
                                 tx: q * from.tx + p * to.minX, ty: q * from.ty + p * to.minY)
    }

    private struct Surface: UIViewRepresentable {
        let image: CGImage
        let from: CGAffineTransform
        let to: CGRect
        let viewport: CGSize
        let progress: Double
        let pipeline: FlightRenderer.Pipeline

        func makeCoordinator() -> FlightRenderer { FlightRenderer(pipeline: pipeline) }

        func makeUIView(context: Context) -> MTKView {
            let view = MTKView(frame: .zero, device: pipeline.device)
            view.isOpaque = false
            view.layer.isOpaque = false
            view.isPaused = true
            view.enableSetNeedsDisplay = true
            view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            view.delegate = context.coordinator
            return view
        }

        func updateUIView(_ view: MTKView, context: Context) {
            context.coordinator.update(image: image, from: from, to: to, viewport: viewport, progress: progress)
            view.setNeedsDisplay()
        }
    }
}

@MainActor
private final class FlightRenderer: NSObject, MTKViewDelegate {
    struct Pipeline {
        let device: any MTLDevice
        let queue: any MTLCommandQueue
        let draw: any MTLRenderPipelineState
    }

    static let pipeline: Pipeline? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cutoutVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cutoutPixel")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let draw = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        return Pipeline(device: device, queue: queue, draw: draw)
    }()

    private struct Flight {
        var origin: SIMD2<Float> = .zero
        var horizontal: SIMD2<Float> = .zero
        var vertical: SIMD2<Float> = .zero
        var viewport: SIMD2<Float> = .zero
        var to: SIMD4<Float> = .zero
        var progress: Float = 0
    }

    private let pipeline: Pipeline
    private let textures: MTKTextureLoader
    private var photo: CGImage?
    private var texture: (any MTLTexture)?
    private var flight = Flight()

    init(pipeline: Pipeline) {
        self.pipeline = pipeline
        textures = MTKTextureLoader(device: pipeline.device)
    }

    func update(image: CGImage, from: CGAffineTransform, to: CGRect, viewport: CGSize, progress: Double) {
        if photo !== image {
            photo = image
            texture = try? textures.newTexture(cgImage: image, options: [.SRGB: false])
        }
        flight = Flight(
            origin: SIMD2(Float(from.tx), Float(from.ty)),
            horizontal: SIMD2(Float(from.a), Float(from.b)),
            vertical: SIMD2(Float(from.c), Float(from.d)),
            viewport: SIMD2(Float(viewport.width), Float(viewport.height)),
            to: SIMD4(Float(to.minX), Float(to.minY), Float(to.width), Float(to.height)),
            progress: Float(progress)
        )
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay()
    }

    func draw(in view: MTKView) {
        guard let texture, flight.viewport.x > 0, flight.viewport.y > 0,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = pipeline.queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline.draw)
        encoder.setVertexBytes(&flight, length: MemoryLayout<Flight>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 32 * 16 * 6)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    // The center bows and the corners stagger while the photo moves to its
    // final rect: a small mesh with a transient lift and lighting, drawn only
    // during the flight.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Flight {
        float2 origin, horizontal, vertical, viewport;
        float4 to;
        float progress;
    };
    struct Vertex {
        float4 position [[position]];
        float2 uv;
        float shade;
    };
    vertex Vertex cutoutVertex(uint id [[vertex_id]], constant Flight &flight [[buffer(0)]]) {
        const float2 corners[6] = {float2(0,0), float2(1,0), float2(0,1), float2(0,1), float2(1,0), float2(1,1)};
        uint tile = id / 6;
        float2 uv = (float2(tile % 32, tile / 32) + corners[id % 6]) / float2(32, 16);
        float2 sourceCenter = flight.origin + (flight.horizontal + flight.vertical) * 0.5;
        float2 direction = (flight.to.xy + flight.to.zw * 0.5) - sourceCenter;
        float2 edge = mix(1.0 - uv, uv, step(0.0, direction));
        float lead = length(edge * float2(0.775, 0.632));
        float travel = saturate(flight.progress / (1.0 - lead * 0.225));
        travel = 1.0 - (1.0 - travel) * (1.0 - travel);
        float2 source = flight.origin + uv.x * flight.horizontal + uv.y * flight.vertical;
        float2 point = mix(source, flight.to.xy + uv * flight.to.zw, travel);
        float2 dome = sin(uv * 3.14159265);
        float shape = (dome.x * dome.y + lead) * 0.5;
        float envelope = 4.0 * flight.progress * (1.0 - flight.progress);
        float2 centered = point / flight.viewport - 0.5;
        centered *= 1.0 + envelope * shape * 0.085;
        Vertex result;
        result.position = float4(centered * float2(2.0, -2.0), 0.0, 1.0);
        result.uv = uv;
        result.shade = envelope * (shape - 0.5) * 0.36;
        return result;
    }
    fragment half4 cutoutPixel(Vertex point [[stage_in]], texture2d<half> photo [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        half4 pixel = photo.sample(smooth, point.uv);
        return half4(clamp(pixel.rgb * half(1.0 + point.shade), 0.0h, pixel.a), pixel.a);
    }
    """
}
