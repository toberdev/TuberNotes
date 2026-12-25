import Foundation

/// The laser of someone presenting: where it points, and the light it leaves
/// behind where it was drawn. It is light and never ink: the renderer holds it
/// while it shows, and nothing is told of it (`Docs/Contract.md`, *The laser
/// draws nothing that lasts*). A value, timed by whoever holds it.
struct LaserTrail {
    /// How long a place stays lit as it was, and then how long it takes to go.
    static let stays = 0.6, fades = 0.7
    /// How long the light itself takes to come and to go.
    static let goes = 0.18
    /// The most places kept: a second and a half of a Pencil's.
    static let most = 480
    /// Places nearer than this, in page points, are one.
    static let step: Float = 0.35
    /// How strong the light behind is beside the light itself.
    static let trail: Float = 0.55, halo: Float = 0.38

    private struct Place {
        var at: SIMD2<Float>
        var time: Double
        /// Nothing joins it to the one before.
        var begins: Bool
    }

    private var places: [Place] = []
    private var tip: SIMD2<Float>?
    private var came = 0.0
    private var left: Double?
    private(set) var isDrawing = false

    private static func apart(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { hypot(a.x - b.x, a.y - b.y) }

    /// The light at `point`: drawing leaves some behind it, hovering none.
    mutating func point(at point: SIMD2<Float>, drawing: Bool, now: Double) {
        if tip == nil || left != nil { came = now }
        let begins = drawing && !isDrawing
        (tip, left, isDrawing) = (point, nil, drawing)
        guard drawing else { return }
        if !begins, let last = places.last, Self.apart(last.at, point) < Self.step { return }
        places.append(Place(at: point, time: now, begins: begins))
        if places.count > Self.most { places.removeFirst(places.count - Self.most) }
    }

    /// The Pencil or the finger is away; what it left goes in its own time.
    mutating func lift(now: Double) {
        isDrawing = false
        if tip != nil, left == nil { left = now }
    }

    /// Lets go of what has gone.
    mutating func tidy(now: Double) {
        if let gone = places.firstIndex(where: { now < $0.time + Self.stays + Self.fades }) { places.removeFirst(gone) } else { places = [] }
        if let left, now >= left + Self.goes { tip = nil }
    }

    /// Whether any of it is to be drawn.
    var isLit: Bool { tip != nil || !places.isEmpty }
    /// Whether the next frame is another than this one with nothing moved.
    func changes(now: Double) -> Bool { !places.isEmpty || tip != nil && (left != nil || now < came + Self.goes) }

    private static func strength(of place: Place, now: Double) -> Float {
        Float(min(max(1 - (now - place.time - stays) / fades, 0), 1))
    }

    /// `Laser` in `InkShaders`: light along a line, as wide as `radius` of the
    /// glass's own points and as strong as each end says, its edge spread when
    /// `softness` is 1.
    struct Light: Equatable {
        var from: SIMD2<Float>
        var to: SIMD2<Float>
        var strength: SIMD2<Float>
        var radius: Float
        var softness: Float
    }

    /// What is drawn at `now` in a glass where the light is `radius` of its
    /// points.
    func lights(radius: Float, now: Double) -> [Light] {
        var lights: [Light] = []
        lights.reserveCapacity(places.count + 2)
        for n in places.indices {
            let here = places[n], before = here.begins || n == places.startIndex ? here : places[n - 1]
            let strength = SIMD2(Self.strength(of: before, now: now), Self.strength(of: here, now: now)) * Self.trail
            if max(strength.x, strength.y) > 0 {
                lights.append(Light(from: before.at, to: here.at, strength: strength, radius: radius * 0.4, softness: 0))
            }
        }
        if let tip {
            let shown = left.map { 1 - (now - $0) / Self.goes } ?? min(1, (now - came) / Self.goes + 0.4)
            let strength = Float(min(max(shown, 0), 1))
            lights.append(Light(from: tip, to: tip, strength: SIMD2(repeating: strength * Self.halo), radius: radius * 2.6, softness: 1))
            lights.append(Light(from: tip, to: tip, strength: SIMD2(repeating: strength), radius: radius, softness: 0))
        }
        return lights
    }
}
