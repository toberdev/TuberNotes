import UIKit

/// What moves the pages: a finger or a pointer, and the Pencil too in a
/// notebook open to read only, where it has no ink to make
/// (`Docs/Contract.md`, *Only a finger or a pointer turns a page*).
enum CanvasTouches {
    static func navigating(isReading: Bool, isLaser: Bool = false) -> [NSNumber] {
        // With the laser in hand it points there too.
        let types: [UITouch.TouchType] = [.direct, .indirectPointer] + (isReading && !isLaser ? [.pencil] : [])
        return types.map { NSNumber(value: $0.rawValue) }
    }
}
