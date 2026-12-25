import AVFoundation
import Foundation
import Observation
import TNCore
import TNFormat
import TNModel

/// The one recording being made, for the whole app: it goes on while the
/// person turns pages, opens another notebook or leaves the app.
@MainActor @Observable
package final class Recorder {
    package enum Phase: Equatable, Sendable {
        case starting, recording
        case paused
        /// Paused by a call or another app, and it goes on when that is over.
        case interrupted
        case finishing
    }

    package struct Session: Equatable, Sendable {
        package let id: RecordingID
        package let document: NotebookID
        /// What its words are read as, or nil where nothing reads them.
        package let language: String?
        package fileprivate(set) var phase: Phase
    }

    /// What the recognizer has heard of it.
    package struct Words: Equatable, Sendable {
        package enum State: Equatable, Sendable { case listening, downloading(Double), failed }
        package var state = State.listening
        package var lines: [TranscriptLine] = []
        /// The line being said.
        package var guess = ""
    }

    package private(set) var session: Session?
    package private(set) var words = Words()
    @ObservationIgnored package var say: (String) -> Void = { _ in }

    @ObservationIgnored private let store: SpaceStore
    @ObservationIgnored private let source: any AudioSource
    @ObservationIgnored private let book: RecordingBook
    @ObservationIgnored private var capture: AudioCapture?
    @ObservationIgnored private var listening: Task<[TranscriptLine]?, Never>?
    @ObservationIgnored private var events: Task<Void, Never>?
    @ObservationIgnored private var recovery: Task<Bool, Never>?
    @ObservationIgnored private let limit: Int

    package init(store: SpaceStore, source: any AudioSource, book: RecordingBook, limit: Int = 8 * 60 * 60 * 1000) {
        self.store = store
        self.source = source
        self.book = book
        self.limit = limit
        let heard = source.events
        events = Task { [weak self] in
            for await event in heard { await self?.heard(event) }
        }
    }

    deinit { events?.cancel() }

    /// How long it is, in milliseconds, and how loud it is now, from 0 to 1.
    /// Asked for by what draws them, a frame at a time.
    package var length: Int { capture?.reading.length ?? 0 }
    package var level: Float { session?.phase == .recording ? capture?.reading.level ?? 0 : 0 }

    private func journal(_ id: RecordingID) -> URL { store.recordingDirectory.appendingPathComponent("\(id).aac") }

    /// Starts one in `document`, its words read as `language`. False, having
    /// said why, when it could not.
    @discardableResult
    package func start(in document: NotebookID, language: String?) async -> Bool {
        // One that a crash or a full iPad left is kept first: this one is
        // written where it is.
        guard session == nil, await recover(), session == nil else { return false }
        let id = RecordingID()
        session = Session(id: id, document: document, language: language, phase: .starting)
        words = Words()
        do {
            guard await source.isAllowed() else { throw RecordingFault.microphoneOff }
            try await store.makeRecordingDirectory()
            try await store.setUnfinishedRecording(.init(
                id: id, document: document, language: language, marks: [.init(at: 0, start: Self.now)]
            ))
            let capture = try AudioCapture(journal: journal(id), limit: limit) { [weak self] end in
                Task { @MainActor [weak self] in await self?.ended(id, end) }
            }
            self.capture = capture
            if let language { listen(to: capture, as: language) }
            try await source.start { capture.take($0) }
            session?.phase = .recording
            return true
        } catch {
            TNLog.event(.recording, "a recording did not start: \(error)")
            say(error as? RecordingFault == .microphoneOff
                ? "TuberNotes can't use the microphone. Turn it on in Settings, under Apps, TuberNotes."
                : "Couldn't start recording. Close any other app that is using the microphone, and try again.")
            await source.stop()
            _ = capture?.close()
            await clear()
            return false
        }
    }

    package func pause() async {
        guard session?.phase == .recording else { return }
        session?.phase = .paused
        await rest()
    }

    package func resume() async {
        guard let phase = session?.phase, phase == .paused || phase == .interrupted, let capture else { return }
        session?.phase = .starting
        do {
            try await source.start { capture.take($0) }
            session?.phase = .recording
        } catch {
            TNLog.event(.recording, "a recording did not go on: \(error)")
            session?.phase = phase
            say("Couldn't go on recording. Close any other app that is using the microphone, and try again.")
        }
    }

    /// Ends it and keeps it. Its last words come after.
    package func stop() async {
        guard let session, session.phase != .finishing, session.phase != .starting, let capture else { return }
        self.session?.phase = .finishing
        await source.stop()
        let length = capture.close()
        do {
            guard let recording = try await keep(session.id, in: session.document, marks: capture.stretches, length: length) else { return await clear() }
            if let language = session.language {
                if let listening, capture.wordsAreWhole {
                    book.finish(recording, in: session.document, as: language, listening)
                } else {
                    listening?.cancel()
                    book.read(recording, in: session.document, as: language)
                }
            }
            listening = nil
            await book.load(session.document)
            await clear()
        } catch {
            // The file and the note of it stay, for `recover` to keep.
            TNLog.event(.recording, "a recording was not kept: \(error)")
            say(Self.unsaved)
            listening?.cancel()
            listening = nil
            self.capture = nil
            self.session = nil
        }
    }

    /// What a crash cut off, or what could not be saved: kept as far as it
    /// got, and read from its audio. Asked for as the app opens, and before
    /// another is made. False, having said why, when there is one that still
    /// can't be saved, whose file stays.
    @discardableResult
    package func recover() async -> Bool {
        if let recovery { return await recovery.value }
        guard session == nil else { return true }
        let recovery = Task { await takeUp() }
        self.recovery = recovery
        defer { self.recovery = nil }
        return await recovery.value
    }

    private func takeUp() async -> Bool {
        guard let unfinished = await store.unfinishedRecording() else { return true }
        let journal = journal(unfinished.id)
        do {
            // Kept already, when what cut it off came between that and here.
            let isKept = try await store.recordings(of: unfinished.document).recordings.contains { $0.id == unfinished.id }
            if !isKept, try store.fileSystem.exists(journal),
               let recording = try await keep(unfinished.id, in: unfinished.document, marks: unfinished.marks, length: nil) {
                await book.load(unfinished.document)
                if let language = unfinished.language { book.read(recording, in: unfinished.document, as: language) }
            }
        } catch {
            TNLog.event(.recording, "what was left of a recording was not kept: \(error)")
            // Sound that plays is not thrown away for want of room to keep it.
            if let length = try? AudioFile.length(of: journal), length >= Self.shortest {
                say(Self.unsaved)
                return false
            }
        }
        await clear()
        return true
    }

    private static let unsaved = "Couldn't save the last recording. Check that the iPad has storage left, then open TuberNotes again."

    // MARK: Pieces

    /// The audio in the file that is kept, beside the document. Nil for one
    /// too short to be meant, or whose document has been deleted.
    private func keep(_ id: RecordingID, in document: NotebookID, marks: [AudioCapture.Mark], length: Int?) async throws -> Recording? {
        let made = store.recordingDirectory.appendingPathComponent("\(id).m4a")
        if try store.fileSystem.exists(made) { try store.fileSystem.remove(made) }
        if let length, length < Self.shortest { return nil }
        try await AudioFile.finish(journal(id), as: made)
        let length = try length ?? AudioFile.length(of: made)
        let stretches = SpaceStore.UnfinishedRecording(id: id, document: document, language: nil, marks: marks).stretches(length: length)
        guard length >= Self.shortest, !stretches.isEmpty else { return nil }
        let recording = Recording(id: id, audio: AssetRef(id: AssetID(), format: .m4a), stretches: stretches)
        let isKept = try await store.keep(recording, audio: try store.fileSystem.readMapped(made), in: document)
        return isKept ? recording : nil
    }

    private static let shortest = 300
    private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func clear() async {
        listening?.cancel()
        listening = nil
        capture = nil
        await store.clearRecordingDirectory()
        do { try await store.setUnfinishedRecording(nil) } catch { TNLog.event(.recording, "the note of a recording stayed: \(error)") }
        session = nil
    }

    /// The microphone stopped with the recording still open, and the note of
    /// it brought up to where it is.
    private func rest() async {
        await source.stop()
        guard let session, let capture else { return }
        capture.beginStretch()
        let marks = capture.stretches
        guard !marks.isEmpty else { return }
        do {
            try await store.setUnfinishedRecording(.init(id: session.id, document: session.document, language: session.language, marks: marks))
        } catch {
            TNLog.event(.recording, "the note of a recording was not brought up to date: \(error)")
        }
    }

    private func listen(to capture: AudioCapture, as language: String) {
        let heard = book.speech.read(.live(capture.words), in: language)
        listening = Task { [weak self] in
            var lines: [TranscriptLine] = []
            do {
                for try await event in heard {
                    self?.take(event)
                    if case .line(let line) = event { lines.append(line) }
                }
                return Task.isCancelled ? nil : lines
            } catch {
                TNLog.event(.recording, "the words were not heard: \(error)")
                self?.words.state = .failed
                return nil
            }
        }
    }

    private func take(_ event: SpeechEvent) {
        switch event {
        case .downloading(let done): words.state = done < 1 ? .downloading(done) : .listening
        case .guess(let guess): if words.guess != guess { words.guess = guess }
        case .line(let line): words.lines.append(line)
        }
    }

    private func heard(_ event: AudioSourceEvent) async {
        switch event {
        case .interrupted:
            guard session?.phase == .recording else { return }
            session?.phase = .interrupted
            await rest()
        case .resumable:
            if session?.phase == .interrupted { await resume() }
        case .changed:
            guard session?.phase == .recording else { return }
            session?.phase = .interrupted
            await rest()
            await resume()
        }
    }

    private func ended(_ id: RecordingID, _ end: AudioCapture.End) async {
        guard session?.id == id else { return }
        switch end {
        case .full: say("The recording stopped at eight hours, the longest one can be.")
        case .failed(let detail):
            TNLog.event(.recording, "a recording ended: \(detail)")
            say("The recording stopped, because its audio couldn't be written. Check that the iPad has storage left.")
        }
        await stop()
    }
}
