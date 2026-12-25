import AVFoundation

/// The one place a recording's audio is opened or made: the file it is
/// written to as it is heard, the file that is kept, and a kept one read
/// again.
enum AudioFile {
    /// What a recording is made of: speech, in one channel.
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
    private static let bitRate = 64_000

    /// AAC in ADTS, where each piece of sound carries its own header. It has
    /// no index to be written at the end, as `.m4a` has, so a file cut off by
    /// a crash plays to where it stopped.
    static func journal(at url: URL) throws -> AVAudioFile {
        try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: bitRate,
            ],
            commonFormat: format.commonFormat, interleaved: format.isInterleaved
        )
    }

    /// The same sound in the file that is kept. Nothing is encoded again.
    static func finish(_ journal: URL, as url: URL) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: journal), presetName: AVAssetExportPresetPassthrough) else {
            throw RecordingFault.audio("no export session for \(journal.lastPathComponent)")
        }
        try await session.export(to: url, as: .m4a)
    }

    static func reading(_ url: URL) throws -> AVAudioFile { try AVAudioFile(forReading: url) }

    /// In milliseconds.
    static func length(of url: URL) throws -> Int {
        let file = try reading(url)
        return Int(Double(file.length) / file.fileFormat.sampleRate * 1000)
    }

    static func player(_ url: URL) throws -> AVAudioPlayer { try AVAudioPlayer(contentsOf: url) }
}

package enum RecordingFault: Error, Equatable, CustomStringConvertible {
    /// The person has not let the app use the microphone.
    case microphoneOff
    case audio(String)
    /// No recognizer on this iPad reads the language.
    case language(String)

    package var description: String {
        switch self {
        case .microphoneOff: "the microphone is off for this app"
        case .audio(let detail): "audio: \(detail)"
        case .language(let language): "nothing here reads \(language)"
        }
    }
}

/// One format of sound made another, a piece at a time.
final class AudioConversion {
    private let converter: AVAudioConverter
    var input: AVAudioFormat { converter.inputFormat }

    init(from input: AVAudioFormat, to output: AVAudioFormat) throws {
        guard let converter = AVAudioConverter(from: input, to: output) else {
            throw RecordingFault.audio("\(input) does not convert to \(output)")
        }
        // An array of microphones becomes one channel of all of them.
        converter.downmix = true
        self.converter = converter
    }

    /// `buffer` in the new format, or nil while the converter keeps it to
    /// go with the next.
    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let room = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let made = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else {
            throw RecordingFault.audio("no room for \(room) frames")
        }
        nonisolated(unsafe) var isGiven = false
        nonisolated(unsafe) let buffer = buffer
        var error: NSError?
        let status = converter.convert(to: made, error: &error) { _, status in
            guard !isGiven else {
                status.pointee = .noDataNow
                return nil
            }
            isGiven = true
            status.pointee = .haveData
            return buffer
        }
        if status == .error { throw error ?? RecordingFault.audio("a conversion failed") }
        return made.frameLength > 0 ? made : nil
    }
}
