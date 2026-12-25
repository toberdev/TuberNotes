import Foundation
import Observation
import TNCore
import TNFormat
import TNModel

/// The recordings of the documents someone is looking at, and what is done
/// to one once it is made: named, read, deleted. The store has them; this
/// holds what it last said, for the lists to draw.
@MainActor @Observable
package final class RecordingBook {
    /// How far the reading of a recording's words has got.
    package enum Reading: Equatable, Sendable {
        case waiting
        case downloading(Double)
        case reading
        case failed
    }

    package private(set) var held: [NotebookID: SpaceStore.HeldRecordings] = [:]
    package private(set) var readings: [RecordingID: Reading] = [:]
    /// The words of the ones being read, so far.
    package private(set) var partial: [RecordingID: [TranscriptLine]] = [:]
    /// What could not be done, for the person.
    @ObservationIgnored package var say: (String) -> Void = { _ in }

    @ObservationIgnored let store: SpaceStore
    @ObservationIgnored let speech: any SpeechReading
    /// Read one at a time: a recognizer takes all the iPad has.
    @ObservationIgnored private var last: Task<Void, Never>?

    package init(store: SpaceStore, speech: any SpeechReading) {
        self.store = store
        self.speech = speech
    }

    package func recordings(of document: NotebookID) -> [Recording] { held[document]?.recordings ?? [] }

    package func load(_ document: NotebookID) async {
        do {
            let held = try await store.recordings(of: document)
            for (id, fault) in held.faults { TNLog.event(.recording, "\(id) does not read: \(fault)") }
            self.held[document] = held
        } catch {
            TNLog.event(.recording, "the recordings of \(document) do not read: \(error)")
        }
    }

    package func audio(of recording: Recording, in document: NotebookID) -> URL { store.assetURL(recording.audio, of: document) }

    /// An empty name is none.
    package func rename(_ recording: RecordingID, _ name: String, in document: NotebookID) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        await change(document, "Couldn't rename the recording.") { store throws(FormatFault) in
            try await store.name(recording, name.isEmpty ? nil : name, in: document)
        }
    }

    package func delete(_ recording: RecordingID, in document: NotebookID) async {
        await change(document, "Couldn't delete the recording.") { store throws(FormatFault) in try await store.delete(recording, in: document) }
    }

    private func change(_ document: NotebookID, _ refusal: String, _ work: (SpaceStore) async throws(FormatFault) -> Void) async {
        do {
            try await work(store)
        } catch {
            TNLog.event(.recording, "\(refusal) \(error)")
            say(refusal)
        }
        await load(document)
    }

    // MARK: Words

    /// Reads a kept recording's words from its audio, after whatever is
    /// being read already.
    package func read(_ recording: Recording, in document: NotebookID, as language: String) {
        let sound = SpeechSound.file(audio(of: recording, in: document))
        follow(recording.id, in: document, as: language, after: last) { [speech] in speech.read(sound, in: language) }
    }

    /// The words of a recording just made, whose recognizer has been
    /// listening and has the end still to say.
    func finish(_ recording: Recording, in document: NotebookID, as language: String, _ words: Task<[TranscriptLine]?, Never>) {
        readings[recording.id] = .reading
        let before = last
        last = Task {
            let lines = await words.value
            guard let lines else {
                readings[recording.id] = nil
                last = before
                return read(recording, in: document, as: language)
            }
            await keep(lines, of: recording.id, in: document, as: language)
        }
    }

    private func follow(
        _ id: RecordingID, in document: NotebookID, as language: String, after before: Task<Void, Never>?,
        _ start: @escaping @Sendable () -> AsyncThrowingStream<SpeechEvent, any Error>
    ) {
        if let reading = readings[id], reading != .failed { return }
        readings[id] = .waiting
        partial[id] = []
        last = Task {
            await before?.value
            readings[id] = .reading
            do {
                var lines: [TranscriptLine] = []
                for try await event in start() {
                    switch event {
                    case .downloading(let done): readings[id] = done < 1 ? .downloading(done) : .reading
                    case .guess: break
                    case .line(let line):
                        lines.append(line)
                        partial[id] = lines
                    }
                }
                await keep(lines, of: id, in: document, as: language)
            } catch {
                TNLog.event(.recording, "the words of \(id) were not read: \(error)")
                readings[id] = .failed
                partial[id] = nil
            }
        }
    }

    private func keep(_ lines: [TranscriptLine], of id: RecordingID, in document: NotebookID, as language: String) async {
        do {
            try await store.setTranscript(Transcript(language: language, lines: lines), of: id, in: document)
            await load(document)
            readings[id] = nil
        } catch {
            TNLog.event(.recording, "the words of \(id) were not kept: \(error)")
            readings[id] = .failed
        }
        partial[id] = nil
    }

    #if DEBUG
    /// Everything asked for so far has been read.
    package func settled() async { await last?.value }
    #endif
}
