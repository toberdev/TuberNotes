import CoreGraphics
import Foundation
import simd
import Testing
@testable import TNCanvas
@testable import TNModel

/// Where an audience looks from, and the laser's light: values, tried without a
/// canvas (`Docs/Contract.md`, *Presenting*).
@Suite("Presenting: the camera and the laser")
struct PresentValueTests {
    private static let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    /// What of the page a view of `size` shows.
    private func seen(_ camera: AudienceCamera, _ size: CGSize) -> CGRect {
        let origin = camera.origin(in: size)
        return CGRect(x: -origin.x / camera.zoom, y: -origin.y / camera.zoom, width: size.width / camera.zoom, height: size.height / camera.zoom)
    }

    @Test("Whatever is seen on the iPad is all on the other screen, as large as it has room for, and no more of what is off the page than there need be")
    func following() {
        var state: UInt64 = 7
        func roll(_ range: ClosedRange<Double>) -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return range.lowerBound + (range.upperBound - range.lowerBound) * Double(state % 10_000) / 9_999
        }
        for _ in 0..<4_000 {
            let size = CGSize(width: roll(200...3840), height: roll(200...2160))
            let part = CGRect(x: roll(-300...800), y: roll(-300...900), width: roll(20...1400), height: roll(20...1400)), isBoard = roll(0...1) > 0.5
            let camera = AudienceCamera.following(part, on: Self.letter, isBoard: isBoard, in: size), shown = seen(camera, size)
            let wanted = isBoard ? part : part.intersection(Self.letter)
            guard !wanted.isNull, wanted.width > 0, wanted.height > 0 else {
                #expect(camera == .whole(Self.letter, in: size))
                continue
            }
            #expect(shown.insetBy(dx: -0.01, dy: -0.01).contains(wanted), "\(wanted) in \(shown)")
            guard !isBoard else { continue }
            // Past the page there is only as much as the screen's shape makes.
            #expect(shown.width <= Self.letter.width + 0.01 ? shown.minX >= -0.01 && shown.maxX <= Self.letter.maxX + 0.01 : abs(shown.midX - 306) < 0.01)
            #expect(shown.height <= Self.letter.height + 0.01 ? shown.minY >= -0.01 && shown.maxY <= Self.letter.maxY + 0.01 : abs(shown.midY - 396) < 0.01)
        }
    }

    @Test("It glides to where it is going, nearer in every frame, and gets there")
    func eases() {
        let goal = AudienceCamera(centre: CGPoint(x: 300, y: 500), zoom: 3)
        var camera = AudienceCamera(centre: CGPoint(x: 100, y: 100), zoom: 0.5), left = Double.infinity, frames = 0
        while camera != goal, frames < 200 {
            camera = camera.eased(to: goal, over: 1.0 / 60)
            let now = hypot(goal.centre.x - camera.centre.x, goal.centre.y - camera.centre.y)
            #expect(now <= left && camera.zoom <= 3.0001)
            left = now
            frames += 1
        }
        #expect(camera == goal && frames < 90, "within a second and a half")
    }

    @Test("Drawing leaves light behind it that goes in its own time; hovering leaves none; lifting puts the point out")
    func trail() {
        var trail = LaserTrail()
        #expect(!trail.isLit && !trail.changes(now: 0))
        trail.point(at: SIMD2(10, 10), drawing: false, now: 0)
        trail.point(at: SIMD2(90, 10), drawing: false, now: 0.1)
        #expect(trail.lights(radius: 5, now: 0.4).count == 2, "the light and its glow, and no line")
        #expect(!trail.changes(now: 0.4), "still, it asks for no frames")
        trail.point(at: SIMD2(90, 10), drawing: true, now: 1)
        for step in 1...20 { trail.point(at: SIMD2(90 + Float(step) * 4, 10), drawing: true, now: 1 + Double(step) * 0.01) }
        #expect(trail.lights(radius: 5, now: 1.2).count > 15)
        trail.lift(now: 1.2)
        #expect(!trail.isDrawing && trail.isLit)
        trail.tidy(now: 1.2 + LaserTrail.goes)
        #expect(trail.isLit, "what it left goes later than it does")
        trail.tidy(now: 1.2 + LaserTrail.stays + LaserTrail.fades)
        #expect(!trail.isLit && trail.lights(radius: 5, now: 4).isEmpty)
    }

    @Test("However it is drawn, its light is never stronger than whole, it holds no more than it says, and nothing is joined across a lift")
    func bounds() {
        var trail = LaserTrail(), now = 0.0, state: UInt64 = 99
        func roll(_ below: UInt64) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % below)
        }
        var last: SIMD2<Float>?
        for _ in 0..<20_000 {
            now += Double(roll(20)) / 1000
            if roll(40) == 0 {
                trail.lift(now: now)
                last = nil
            } else {
                let at = (last ?? SIMD2(Float(roll(600)), Float(roll(700)))) + SIMD2(Float(roll(9)) - 4, Float(roll(9)) - 4)
                trail.point(at: at, drawing: roll(10) > 0, now: now)
                last = at
            }
            if roll(5) == 0 { trail.tidy(now: now) }
            guard roll(50) == 0 else { continue }
            let lights = trail.lights(radius: 6, now: now)
            #expect(lights.count <= LaserTrail.most + 2)
            #expect(lights.allSatisfy { $0.strength.min() >= 0 && $0.strength.max() <= 1 && simd_distance($0.from, $0.to) < 60 })
        }
    }
}
