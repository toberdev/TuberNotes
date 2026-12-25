import AVFoundation
import Foundation
import Observation
import TNCore
import TNModel

/// The one recording being listened to.
@MainActor @Observable
package final class RecordingPlayer {
    package struct Item: Equatable, Sendable {
        package let recording: Recording
        package let document: NotebookID
    }

    package private(set) var item: Item?
    package private(set) var isPlaying = false
    package private(set) var speed: Float = 1
    package static let speeds: [Float] = [0.75, 1, 1.25, 1.5, 2]
    @ObservationIgnored package var say: (String) -> Void = { _ in }

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ending: Ending?
    @ObservationIgnored private var interruptions: (any NSObjectProtocol)?

    package init() {
        interruptions = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.pause()
            }
        }
    }

    /// Where it is, in milliseconds. Asked for by what draws it, a frame at
    /// a time.
    package var time: Int { player.map { Int($0.currentTime * 1000) } ?? 0 }

    /// `recording` ready to play from its start, unless it is already the
    /// one here.
    package func open(_ recording: Recording, in document: NotebookID, audio: URL) {
        guard item?.recording.id != recording.id else { return }
        close()
        do {
            let player = try AudioFile.player(audio)
            player.enableRate = true
            player.rate = speed
            let ending = Ending { [weak self] in self?.isPlaying = false }
            player.delegate = ending
            self.ending = ending
            self.player = player
            item = Item(recording: recording, document: document)
        } catch {
            TNLog.event(.recording, "\(recording.id) does not play: \(error)")
            say("Couldn't open the recording's audio.")
        }
    }

    package func play() {
        guard let player else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            TNLog.event(.recording, "the speaker was not to be had: \(error)")
        }
        isPlaying = player.play()
    }

    package func pause() {
        player?.pause()
        isPlaying = false
    }

    package func seek(to time: Int) {
        guard let player else { return }
        player.currentTime = min(max(Double(time) / 1000, 0), player.duration)
    }

    package func skip(_ seconds: Int) { seek(to: time + seconds * 1000) }

    package func setSpeed(_ speed: Float) {
        self.speed = speed
        player?.rate = speed
    }

    package func close() {
        player?.stop()
        player = nil
        ending = nil
        item = nil
        isPlaying = false
    }

    private final class Ending: NSObject, AVAudioPlayerDelegate {
        private let ended: @MainActor () -> Void
        init(_ ended: @escaping @MainActor () -> Void) { self.ended = ended }
        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            Task { @MainActor [ended] in ended() }
        }
    }
}
