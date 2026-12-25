import CoreGraphics
import Testing
@testable import TuberNotes

@Suite("Recording: reading back while it goes on")
struct TranscriptFollowingTests {
    private func place(_ offset: CGFloat, of content: CGFloat, viewport: CGFloat = 400) -> TranscriptFollowing.Place {
        .init(offset: offset, viewport: viewport, content: content)
    }

    @Test("Scrolling up stops it following, words arriving never start it again, and the end does")
    func scrollingUp() {
        var following = TranscriptFollowing()
        #expect(following.isOn)
        // New words under the edge, before it has caught up.
        following.moved(from: place(600, of: 1000), to: place(600, of: 1060))
        #expect(following.isOn, "words arriving are not the person scrolling")

        following.moved(from: place(660, of: 1060), to: place(500, of: 1060))
        #expect(!following.isOn)
        following.moved(from: place(500, of: 1060), to: place(500, of: 1400))
        following.moved(from: place(500, of: 1400), to: place(700, of: 1400))
        #expect(!following.isOn, "part of the way back is still reading")
        following.moved(from: place(700, of: 1400), to: place(985, of: 1400))
        #expect(following.isOn, "within a line of the end")
    }

    @Test("The button takes it up again from anywhere, and turning the iPad doesn't put it off")
    func resuming() {
        var following = TranscriptFollowing()
        following.moved(from: place(600, of: 1000), to: place(100, of: 1000))
        following.resume()
        #expect(following.isOn)
        following.moved(from: place(600, of: 1000), to: place(300, of: 1000, viewport: 500))
        #expect(following.isOn)
    }
}
