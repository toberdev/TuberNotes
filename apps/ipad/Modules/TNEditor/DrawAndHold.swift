import Foundation
import TNModel

/// Draw and hold, for the whole app: whether holding the Pencil still at
/// the end of a fountain, ball or brush stroke makes it the shape it was
/// meant to be, and how long the hold is. The highlighter's hold, which
/// straightens a highlight under its own switch, waits as long. Saved by the
/// workspace under a key of its own and told to every editor, which tells
/// its runtime with the tool (`Docs/Contract.md`, *Draw and hold makes the
/// shape a stroke was meant to be*).
package struct DrawAndHold: Codable, Equatable, Sendable {
    package var isOn: Bool
    package var hold: HoldTime
    /// The shapes a hold may make, each family with its own switch.
    package var shapes: ShapeFamilies

    package init(isOn: Bool, hold: HoldTime, shapes: ShapeFamilies = .all) {
        self.isOn = isOn
        self.hold = hold
        self.shapes = shapes
    }

    /// A record saved before the shapes were a choice has them all.
    package init(from decoder: any Decoder) throws {
        let record = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try record.decode(Bool.self, forKey: .isOn)
        hold = try record.decode(HoldTime.self, forKey: .hold)
        shapes = try record.decodeIfPresent(ShapeFamilies.self, forKey: .shapes) ?? .all
    }

    /// On, at half a second, with every shape.
    package static let builtIn = DrawAndHold(isOn: true, hold: .standard)
}

/// How long the Pencil rests at a stroke's end before the hold turns it,
/// in milliseconds: the choices Settings offers.
package enum HoldTime: Int, Codable, CaseIterable, Sendable {
    case quick = 300
    case standard = 500
    case relaxed = 750
    case long = 1000
    case longest = 1500

    package var seconds: TimeInterval { TimeInterval(rawValue) / 1000 }
}
