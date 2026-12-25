// Turns lines into the shapes they cover: a symbol holds filled paths only.
// Reads `weight<TAB>path` per line, a weight of 0 for a path that is already
// filled, with paths in M, L, C and Z only, and prints each shape's path.
import CoreGraphics
import Foundation

func path(_ text: String) -> CGPath {
    let path = CGMutablePath()
    var numbers: [CGFloat] = []
    var command: Character = " "
    func point(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
    func finish() {
        switch command {
        case "M": path.move(to: point(0))
        case "L": path.addLine(to: point(0))
        case "C": path.addCurve(to: point(4), control1: point(0), control2: point(2))
        case "Z": path.closeSubpath()
        default: break
        }
        numbers = []
    }
    var number = ""
    for character in text + " " {
        if character.isLetter || character == " " {
            if !number.isEmpty { numbers.append(CGFloat(Double(number)!)); number = "" }
            if character.isLetter { finish(); command = character }
        } else {
            number.append(character)
        }
    }
    finish()
    return path
}

func words(_ path: CGPath) -> String {
    var out = ""
    func put(_ letter: String, _ points: [CGPoint]) {
        out += letter + points.map { String(format: "%.3f %.3f", $0.x, $0.y) }.joined(separator: " ")
    }
    var at = CGPoint.zero
    path.applyWithBlock { element in
        let points = element.pointee.points
        switch element.pointee.type {
        case .moveToPoint: put("M", [points[0]]); at = points[0]
        case .addLineToPoint: put("L", [points[0]]); at = points[0]
        case .addQuadCurveToPoint:
            let (control, end) = (points[0], points[1])
            put("C", [
                CGPoint(x: at.x + (control.x - at.x) * 2 / 3, y: at.y + (control.y - at.y) * 2 / 3),
                CGPoint(x: end.x + (control.x - end.x) * 2 / 3, y: end.y + (control.y - end.y) * 2 / 3), end,
            ])
            at = end
        case .addCurveToPoint: put("C", [points[0], points[1], points[2]]); at = points[2]
        case .closeSubpath: out += "Z"
        @unknown default: fatalError("a path element this tool does not know")
        }
    }
    return out
}

while let line = readLine() {
    // Shapes that touch become one, so their overlaps are not drawn twice.
    var whole: CGPath?
    for mark in line.split(separator: "|") {
        let parts = mark.split(separator: "\t")
        let weight = CGFloat(Double(parts[0])!)
        var shape = path(String(parts[1]))
        if weight > 0 { shape = shape.copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 10) }
        shape = shape.normalized(using: .winding)
        whole = whole?.union(shape, using: .winding) ?? shape
    }
    print(words(whole!))
}
