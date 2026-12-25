import AVFoundation
import Foundation
import Speech
import TNFormat

/// What is heard, on its way to the file and to the recognizer. It is handed
/// each piece of sound on the audio system's own thread, a dozen times a
/// second, and nothing of it reaches the main actor: the time and the level
/// are asked for by whatever draws them.
final class AudioCapture: @unchecked Sendable {
    typealias Mark = SpaceStore.UnfinishedRecording.Mark

    enum End: Sendable, Equatable {
        /// As long as a recording may be: its audio is an asset, and an
        /// asset has a limit.
        case full
        case failed(String)
    }

    struct Reading: Sendable, Equatable {
        /// How much is recorded, in milliseconds.
        var length = 0
        /// How loud it is now, 0 to 1.
        var level: Float = 0
    }

    static let longest = 8 * 60 * 60 * 1000
    /// What the recognizer is given.
    static let speech = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    /// About half an hour of sound, held while a language is downloaded.
    private static let backlog = 20_000

    /// What was heard, for the recognizer.
    let words: AsyncStream<AnalyzerInput>
    private let toWords: AsyncStream<AnalyzerInput>.Continuation
    /// Called once, off the main actor, when it can record no more.
    private let ended: @Sendable (End) -> Void
    private let limit: Int

    // Everything below is read and written under the lock.
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var toFile: AudioConversion?
    private let toSpeech: AudioConversion
    private var frames: AVAudioFramePosition = 0
    private var level: Float = 0
    private var marks: [Mark] = []
    private var isAtStart = true
    private var isWhole = true

    init(journal: URL, limit: Int = AudioCapture.longest, ended: @escaping @Sendable (End) -> Void) throws {
        file = try AudioFile.journal(at: journal)
        toSpeech = try AudioConversion(from: AudioFile.format, to: Self.speech)
        (words, toWords) = AsyncStream.makeStream(bufferingPolicy: .bufferingOldest(Self.backlog))
        self.limit = limit
        self.ended = ended
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        let end: End? = lock.withLock {
            guard let file else { return nil }
            do {
                guard let sound = try inOneChannel(buffer) else { return nil }
                if isAtStart {
                    let heard = Date().timeIntervalSince1970 - Double(sound.frameLength) / AudioFile.format.sampleRate
                    marks.append(Mark(at: length, start: Int64(heard * 1000)))
                    isAtStart = false
                }
                try file.write(from: sound)
                frames += AVAudioFramePosition(sound.frameLength)
                level = Self.level(of: sound)
                if let said = try toSpeech.convert(sound), case .dropped = toWords.yield(AnalyzerInput(buffer: said)) { isWhole = false }
                guard length >= limit else { return nil }
                self.file = nil
                return .full
            } catch {
                self.file = nil
                return .failed("\(error)")
            }
        }
        if let end { ended(end) }
    }

    /// What is heard next begins a stretch: after a pause, or another
    /// microphone.
    func beginStretch() {
        lock.withLock {
            isAtStart = true
            level = 0
        }
    }

    var reading: Reading { lock.withLock { Reading(length: length, level: level) } }
    var stretches: [Mark] { lock.withLock { marks } }
    /// Whether the recognizer was given everything that was heard.
    var wordsAreWhole: Bool { lock.withLock { isWhole } }

    /// The file closed and the recognizer told there is no more. Answers how
    /// much was recorded, in milliseconds.
    func close() -> Int {
        lock.withLock {
            file?.close()
            file = nil
            toWords.finish()
            return length
        }
    }

    private var length: Int { Int(Double(frames) / AudioFile.format.sampleRate * 1000) }

    private func inOneChannel(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        if buffer.format == AudioFile.format { return buffer }
        if toFile?.input != buffer.format { toFile = try AudioConversion(from: buffer.format, to: AudioFile.format) }
        return try toFile?.convert(buffer)
    }

    /// From -50 dB, a quiet room, to 0.
    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for at in 0..<Int(buffer.frameLength) { sum += samples[at] * samples[at] }
        let decibels = 10 * log10(max(sum / Float(buffer.frameLength), 1e-10))
        return min(max(1 + decibels / 50, 0), 1)
    }
}
