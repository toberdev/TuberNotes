import Foundation
import TNCore

/// Sound recorded into a notebook or a whiteboard, and what was said in it.
///
/// The document's own, as a page is: it goes where the document goes. Its
/// audio is one asset, and a pause leaves no silence in it, so a place in
/// the audio is a moment only with the stretches: each says when it began.
package struct Recording: Identifiable, Equatable, Sendable {
    package let id: RecordingID
    package let audio: AssetRef
    package let stretches: [RecordingStretch]
    /// Nil until the person names it.
    package var name: String?
    /// Nil until its words have been read.
    package var transcript: Transcript?

    package init(id: RecordingID, audio: AssetRef, stretches: [RecordingStretch], name: String? = nil, transcript: Transcript? = nil) {
        if let fault = Self.fault(audio, stretches) { TNPrecondition.fail(fault) }
        self.id = id
        self.audio = audio
        self.stretches = stretches
        self.name = name
        self.transcript = transcript
    }

    package var began: Date { stretches[0].began }
    /// How long it plays, in milliseconds.
    package var length: Int { stretches.reduce(0) { $0 + $1.length } }

    package static func fault(_ audio: AssetRef, _ stretches: [RecordingStretch]) -> String? {
        if audio.format != .m4a { return "a recording's audio is \(audio.fileName)" }
        if stretches.isEmpty { return "a recording of nothing" }
        if stretches.contains(where: { $0.start <= 0 || $0.length <= 0 }) { return "a stretch of a recording with no start or no length" }
        return nil
    }
}

/// Recorded without a pause: when it began, in milliseconds since 1970, the
/// clock a stroke keeps its time in, and how long it is.
package struct RecordingStretch: Codable, Equatable, Sendable {
    package let start: Int64
    package let length: Int

    package init(start: Int64, length: Int) {
        self.start = start
        self.length = length
    }

    package var began: Date { Date(timeIntervalSince1970: Double(start) / 1000) }
}

/// What was said in a recording, a line for each thing the recognizer
/// finished at once, each with its place in the audio in milliseconds.
package struct Transcript: Codable, Equatable, Sendable {
    /// What it was read as, a BCP 47 tag: `en-US`.
    package let language: String
    package let lines: [TranscriptLine]

    package init(language: String, lines: [TranscriptLine]) {
        self.language = language
        self.lines = lines
    }

    package var text: String { lines.map(\.text).joined(separator: "\n") }

    package var fault: String? {
        if language.isEmpty { return "a transcript in no language" }
        if lines.contains(where: { $0.text.isEmpty || $0.start < 0 || $0.end < $0.start }) { return "a transcript's line with no words or no place" }
        return nil
    }

    /// The line being said at `time`: the last that had begun by then.
    package func line(at time: Int) -> Int? { lines.lastIndex { $0.start <= time } }
}

package struct TranscriptLine: Codable, Equatable, Sendable {
    package let start: Int
    package let end: Int
    package let text: String

    package init(start: Int, end: Int, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}
