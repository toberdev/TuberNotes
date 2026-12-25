import CoreGraphics
import Foundation
import Testing
@testable import TNRender

@Suite("PDF notes: what someone put on a PDF in another app")
struct PDFNotesTests {
    /// The first page of `pdf` as the app draws it, a pixel to a point.
    private struct Picture {
        let width: Int, height: Int
        private var pixels: [UInt8]

        init(_ pdf: Data) throws {
            let page = try #require(PDFSource(data: pdf)?.page(at: 0))
            let extent = try #require(PDFSource.displayExtent(of: page))
            let width = Int(extent.width), height = Int(extent.height)
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try #require(CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: CGFloat(width), y: -CGFloat(height))
                PDFSource.draw(page, extent: extent, in: context)
            }
            (self.width, self.height, self.pixels) = (width, height, pixels)
        }

        /// The color at a place counted from the top left, as red, green and
        /// blue, each on or off.
        func at(_ x: Int, _ y: Int) -> String {
            pixels[(y * width + x) * 4..<(y * width + x) * 4 + 3].map { $0 > 127 ? "1" : "0" }.joined()
        }
    }

    private static let white = "111", red = "100", green = "010", yellow = "110", black = "000"

    private func stream(_ entries: String, _ content: String) -> String {
        "<< \(entries) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
    }

    private func form(_ content: String, box: String = "0 0 10 10", _ more: String = "") -> String {
        stream("/Type /XObject /Subtype /Form /BBox [\(box)] \(more)", content)
    }

    private func pdf(_ marks: String, each: String = "/MediaBox [0 0 400 600]", _ more: [Int: String]) -> Data {
        RawPDF(pages: 1, each: each, [0: "/Annots [\(marks)]"], more).data
    }

    @Test("A note is drawn in its own rectangle, whatever size its drawing was made at")
    func appearance() throws {
        let picture = try Picture(pdf("20 0 R", [
            20: "<< /Subtype /FreeText /Rect [100 400 200 500] /AP << /N 21 0 R >> >>",
            21: form("1 0 0 rg 0 0 5 10 re f"),
        ]))
        #expect(picture.at(120, 150) == Self.red, "the left half")
        #expect(picture.at(180, 150) == Self.white, "the right half")
        #expect(picture.at(90, 150) == Self.white && picture.at(120, 210) == Self.white, "past its rectangle")
    }

    @Test("A drawing's own matrix, and the page's turn, are followed")
    func turned() throws {
        // A quarter turn puts the drawing's left half at the foot.
        let marks = [
            20: "<< /Subtype /Stamp /Rect [100 400 200 500] /AP << /N 21 0 R >> >>",
            21: form("1 0 0 rg 0 0 5 10 re f", "/Matrix [0 1 -1 0 0 0]"),
        ]
        let upright = try Picture(pdf("20 0 R", marks))
        #expect(upright.at(150, 180) == Self.red && upright.at(150, 120) == Self.white)
        let page = try Picture(pdf("20 0 R", each: "/MediaBox [0 0 400 600] /Rotate 90", marks))
        #expect(page.width == 600 && page.height == 400)
        // Turned with the clock: up the page is now to the right.
        #expect(page.at(420, 150) == Self.red && page.at(480, 150) == Self.white)
    }

    @Test("What a drawing uses comes with it, and one that uses itself ends")
    func resources() throws {
        let picture = try Picture(pdf("20 0 R 30 0 R", [
            20: "<< /Subtype /Stamp /Rect [0 500 100 600] /P 10 0 R /AP << /N 21 0 R >> >>",
            21: form("/Inner Do", "/Resources << /XObject << /Inner 22 0 R /Again 21 0 R >> >>"),
            22: form("/Tint cs 0 1 0 sc 0 0 10 10 re f", "/Resources << /ColorSpace << /Tint /DeviceRGB >> >>"),
            30: "<< /Subtype /Ink /Rect [200 500 300 600] /AP << /N 22 0 R >> >>",
        ]))
        #expect(picture.at(50, 50) == Self.green)
        #expect(picture.at(250, 50) == Self.green)
    }

    @Test("A box in a form shows the state it is in")
    func states() throws {
        func box(_ state: String) throws -> Picture {
            try Picture(pdf("20 0 R", [
                20: "<< /Subtype /Widget /Rect [100 400 200 500] /AS /\(state) /AP << /N << /On 21 0 R /Off 22 0 R >> >> >>",
                21: form("1 0 0 rg 0 0 10 10 re f"), 22: form("0 1 0 rg 0 0 10 10 re f"),
            ]))
        }
        #expect(try box("On").at(150, 150) == Self.red)
        #expect(try box("Off").at(150, 150) == Self.green)
        #expect(try box("Gone").at(150, 150) == Self.white)
    }

    @Test("A highlight with no drawing is its color, and the words under it stay")
    func highlight() throws {
        let marks = "<< /Subtype /Highlight /C [1 1 0] /Rect [100 400 200 500] /QuadPoints [100 500 200 500 100 400 200 400] >>"
        let picture = try Picture(RawPDF(
            pages: 1, [0: "/Contents 40 0 R /Annots [\(marks)]"], [40: stream("", "0 0 0 rg 140 440 20 20 re f")]
        ).data)
        #expect(picture.at(110, 110) == Self.yellow && picture.at(190, 190) == Self.yellow)
        #expect(picture.at(150, 150) == Self.black)
        #expect(picture.at(210, 150) == Self.white)
    }

    @Test("What is hidden, a pop-up, a link and a broken note draw nothing, and the rest still do")
    func leftOut() throws {
        let picture = try Picture(pdf("20 0 R 23 0 R 24 0 R 25 0 R 26 0 R 27 0 R 28 0 R 99 0 R", [
            20: "<< /Subtype /FreeText /F 2 /Rect [0 500 100 600] /AP << /N 21 0 R >> >>",
            21: form("1 0 0 rg 0 0 10 10 re f"),
            22: form("1 0 0 rg 0 0 10 10 re f", box: "0 0 0 0"),
            23: "<< /Subtype /Popup /Rect [0 500 100 600] /AP << /N 21 0 R >> >>",
            24: "<< /Subtype /Link /Rect [0 500 100 600] /AP << /N 21 0 R >> >>",
            25: "<< /Subtype /FreeText /F 32 /Rect [0 500 100 600] /AP << /N 21 0 R >> >>",
            26: "<< /Subtype /FreeText /Rect [0 500 100 600] /AP << /N 22 0 R >> >>",
            27: "<< /Subtype /FreeText /AP << /N 21 0 R >> >>",
            28: "<< /Subtype /FreeText /Rect [200 500 300 600] /AP << /N 21 0 R >> >>",
        ]))
        #expect(picture.at(50, 50) == Self.white)
        #expect(picture.at(250, 50) == Self.red)
    }
}
