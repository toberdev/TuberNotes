import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNRecording
@testable import TNSync

/// Sound with something in it, for whatever wants a file of it.
enum TestSound {
    static func tone(seconds: Double, rate: Double = 44_100, channels: AVAudioChannelCount = 1) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate))!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(channels) {
            for at in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][at] = 0.3 * Float(sin(Double(at) * 440 * 2 * .pi / rate)) }
        }
        return buffer
    }

    /// The bytes of a recording as it is kept.
    static func kept(seconds: Double) async throws -> Data {
        let scratch = try Scratch("sound")
        let journal = scratch.root.appendingPathComponent("a.aac"), made = scratch.root.appendingPathComponent("a.m4a")
        let file = try AudioFile.journal(at: journal)
        try file.write(from: tone(seconds: seconds, rate: AudioFile.format.sampleRate))
        file.close()
        try await AudioFile.finish(journal, as: made)
        return try Data(contentsOf: made)
    }
}

/// A microphone a test speaks into.
final class FakeMicrophone: AudioSource {
    let events: AsyncStream<AudioSourceEvent>
    let send: AsyncStream<AudioSourceEvent>.Continuation
    private struct State {
        var take: (@Sendable (AVAudioPCMBuffer) -> Void)?
        var isAllowed = true
        var starts = 0
        var isBroken = false
    }
    private let state = Mutex(State())

    init(isAllowed: Bool = true) {
        (events, send) = AsyncStream.makeStream()
        state.withLock { $0.isAllowed = isAllowed }
    }

    func isAllowed() async -> Bool { state.withLock { $0.isAllowed } }
    func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws {
        try state.withLock {
            if $0.isBroken { throw RecordingFault.audio("broken") }
            $0.take = take
            $0.starts += 1
        }
    }
    func stop() async { state.withLock { $0.take = nil } }

    var isOn: Bool { state.withLock { $0.take != nil } }
    var starts: Int { state.withLock { $0.starts } }
    func breaks(_ isBroken: Bool) { state.withLock { $0.isBroken = isBroken } }

    func hear(_ seconds: Double, rate: Double = 44_100, channels: AVAudioChannelCount = 1) {
        let take = state.withLock { $0.take }
        for _ in 0..<Int((seconds / 0.1).rounded()) { take?(TestSound.tone(seconds: 0.1, rate: rate, channels: channels)) }
    }
}

@Suite("Recordings in the library")
struct RecordingStoreTests {
    private let audio = Data((0..<4000).map { UInt8($0 & 255) })
    private func recording(at start: Int64 = 1_800_000_000_000, name: String? = nil, words: String? = nil) -> Recording {
        Recording(
            id: RecordingID(), audio: AssetRef(id: AssetID(), format: .m4a),
            stretches: [RecordingStretch(start: start, length: 2000), RecordingStretch(start: start + 60_000, length: 500)], name: name,
            transcript: words.map { Transcript(language: "en-US", lines: [TranscriptLine(start: 0, end: 900, text: $0)]) }
        )
    }

    @Test("A recording is kept with its audio, in a notebook and in a whiteboard, listed the oldest first, and still there when the library opens again")
    func keeps() async throws {
        let scratch = try Scratch("recordings")
        let library = try LibraryStore(base: scratch.root)
        let notebook = try #require(try await library.createNotebook(named: "Notes", in: "").notebookID)
        let board = try #require(try await library.createWhiteboard(named: "Map", in: "").notebookID)
        let second = recording(at: 1_800_000_900_000, name: "Second", words: "Hello."), first = recording()
        for document in [notebook, board] {
            for one in [second, first] {
                let mine = Recording(id: RecordingID(), audio: one.audio, stretches: one.stretches, name: one.name, transcript: one.transcript)
                #expect(try await library.space.keep(mine, audio: audio, in: document))
            }
        }
        let again = try LibraryStore(base: scratch.root)
        for document in [notebook, board] {
            let held = try await again.space.recordings(of: document)
            #expect(held.recordings.map(\.stretches) == [first.stretches, second.stretches])
            #expect(held.recordings.map(\.name) == [nil, "Second"] && held.recordings[1].transcript == second.transcript)
            #expect(held.recordings[0].length == 2500 && held.faults.isEmpty)
            #expect(try await again.space.readAsset(first.audio, of: document) == audio)
        }
        // The documents open as they did, and a save beside one leaves it.
        let opened = try await again.space.load(notebook)
        #expect(opened.index.pageIDs.count == 1 && opened.pageFaults.isEmpty)
        #expect(try await again.space.loadWhiteboard(board).boards.count == 1)
        let page = PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank))
        let write = PageWrite(file: .empty(pageID: page.id), ink: .unchanged, layerFiles: [])
        _ = try await again.space.save(SaveBatch(index: opened.index.withPages(opened.index.pages + [page]), indexChanged: true, pages: [write]), of: notebook)
        #expect(try await again.space.recordings(of: notebook).recordings.count == 2)
        #expect(try await again.space.load(notebook).index.pageIDs == opened.index.pageIDs + [page.id])
    }

    @Test("A name and a transcript change alone, and a name can be taken off")
    func changes() async throws {
        let scratch = try Scratch("recordings")
        let library = try LibraryStore(base: scratch.root)
        let notebook = try #require(try await library.createNotebook(named: "Notes", in: "").notebookID)
        let made = recording(name: "One", words: "Hello.")
        _ = try await library.space.keep(made, audio: audio, in: notebook)
        try await library.space.name(made.id, nil, in: notebook)
        let words = Transcript(language: "es-ES", lines: [])
        try await library.space.setTranscript(words, of: made.id, in: notebook)
        let held = try #require(try await library.space.recordings(of: notebook).recordings.first)
        #expect(held.name == nil && held.transcript == words && held.stretches == made.stretches)
        await #expect(throws: FormatFault.self) {
            try await library.space.setTranscript(Transcript(language: "en", lines: [TranscriptLine(start: 5, end: 1, text: "x")]), of: made.id, in: notebook)
        }
    }

    @Test("A deleted recording is gone with its words and its audio, and the others stay; one in a notebook deleted for good is not kept")
    func deletes() async throws {
        let scratch = try Scratch("recordings")
        let library = try LibraryStore(base: scratch.root)
        let notebook = try #require(try await library.createNotebook(named: "Notes", in: "").notebookID)
        let gone = recording(name: "Gone", words: "Secret."), stays = recording(at: 1_800_000_900_000)
        for one in [gone, stays] { _ = try await library.space.keep(one, audio: audio, in: notebook) }
        try await library.space.delete(gone.id, in: notebook)
        #expect(try await library.space.recordings(of: notebook).recordings == [stays])
        #expect(try await library.space.assets(of: notebook.raw) == [stays.audio])
        #expect(try await library.space.deletedAudio(of: notebook.raw) == [gone.audio])
        let node = try #require(try await library.space.nodes(under: notebook).first { $0.id == gone.id.raw })
        #expect(node.fields["transcript"] == nil && node.fields["name"] == nil)
        // What came back too late for it sets nothing.
        try await library.space.name(gone.id, "Back", in: notebook)
        #expect(try await library.space.recordings(of: notebook).recordings == [stays])

        try await library.space.dropNotebook(notebook)
        #expect(try await !library.space.keep(recording(), audio: audio, in: notebook))
        #expect(try await library.space.assets(of: notebook.raw).isEmpty)
    }

    @Test("A copy of a notebook and of a whiteboard has its recordings, under identities of their own, and deleting one leaves the other's audio")
    func duplicates() async throws {
        let scratch = try Scratch("recordings")
        let library = try LibraryStore(base: scratch.root)
        for item in [try await library.createNotebook(named: "Notes", in: ""), try await library.createWhiteboard(named: "Map", in: "")] {
            let source = try #require(item.notebookID)
            let made = recording(name: "One", words: "Hello.")
            _ = try await library.space.keep(made, audio: audio, in: source)
            let copy = try #require(try await library.duplicateNotebook(at: item.relativePath).notebookID)
            let held = try #require(try await library.space.recordings(of: copy).recordings.first)
            #expect(held.id != made.id && held.name == made.name && held.transcript == made.transcript && held.stretches == made.stretches)
            try await library.space.delete(made.id, in: source)
            #expect(try await library.space.readAsset(held.audio, of: copy) == audio)
        }
    }

    @Test("A recording whose record does not read is said to, and the others are listed")
    func refusesOne() async throws {
        let scratch = try Scratch("recordings")
        let library = try LibraryStore(base: scratch.root)
        let notebook = try #require(try await library.createNotebook(named: "Notes", in: "").notebookID)
        let good = recording(), bad = [recording(), recording(), recording()]
        for one in [good] + bad { _ = try await library.space.keep(one, audio: audio, in: notebook) }
        let picture = AssetRef(id: AssetID(), format: .heic).fileName
        let bodies = [
            #"{"audio":"\#(good.audio.fileName)","stretches":[]}"#, #"{"audio":"\#(picture)","stretches":[{"length":5,"start":5}]}"#,
            #"{"audio":"\#(good.audio.fileName)","stretches":[{"length":5,"start":5}],"later":1}"#,
        ]
        for (one, body) in zip(bad, bodies) { try await library.space.write(Data(body.utf8), to: "recording", of: one.id.raw, in: notebook.raw) }
        let held = try await library.space.recordings(of: notebook)
        #expect(held.recordings == [good] && Set(held.faults.keys) == Set(bad.map(\.id)))
    }

    @Test("A recording crosses a sync with its audio, and a deleted one goes from both iPads and from the cloud, and does not come back")
    func syncs() async throws {
        let cloud = FakeCloud()
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        let notebook = try #require(try await a.library.createNotebook(named: "Notes", in: "").notebookID)
        let made = recording(name: "One", words: "Hello.")
        _ = try await a.library.space.keep(made, audio: audio, in: notebook)
        try await a.sync()
        try await b.sync()
        #expect(try await b.library.space.recordings(of: notebook).recordings == [made])
        #expect(try await b.library.space.readAsset(made.audio, of: notebook) == audio)
        #expect(cloud.paths.contains { $0.hasSuffix(made.audio.fileName) })

        try await b.library.space.delete(made.id, in: notebook)
        try await b.sync()
        #expect(try await b.library.space.assets(of: notebook.raw).isEmpty, "it was not fetched again")
        for _ in 0..<2 { try await a.sync(); try await b.sync() }
        for iPad in [a, b] {
            #expect(try await iPad.library.space.recordings(of: notebook) == .init())
            #expect(try await iPad.library.space.assets(of: notebook.raw).isEmpty)
        }
        #expect(!cloud.paths.contains { $0.hasSuffix(made.audio.fileName) }, "\(cloud.paths)")
    }
}

extension SpaceStore {
    fileprivate func write(_ data: Data, to field: String, of object: UUID, in scope: UUID) throws {
        _ = try space.commit(scope: scope) { sets in sets.set(object, field, data) }
    }
}

@Suite("Recording")
@MainActor
struct RecorderTests {
    private let scratch: Scratch
    private let library: LibraryStore
    private let microphone: FakeMicrophone
    private let book: RecordingBook
    private let recorder: Recorder
    private let said = Said()
    private final class Said { var lines: [String] = [] }

    private static let script = [
        TranscriptLine(start: 0, end: 900, text: "Today we are looking at limits."), TranscriptLine(start: 1000, end: 1900, text: "Next, continuity."),
    ]

    private init(speech: ScriptedSpeech, isAllowed: Bool = true, limit: Int = 60_000) throws {
        scratch = try Scratch("recorder")
        library = try LibraryStore(base: scratch.root)
        microphone = FakeMicrophone(isAllowed: isAllowed)
        book = RecordingBook(store: library.space, speech: speech)
        recorder = Recorder(store: library.space, source: microphone, book: book, limit: limit)
        let said = said
        recorder.say = { said.lines.append($0) }
        book.say = { said.lines.append($0) }
    }

    init() throws { try self.init(speech: ScriptedSpeech(Self.script)) }

    private func notebook() async throws -> NotebookID {
        try #require(try await library.createNotebook(named: "Notes", in: "").notebookID)
    }

    private var leftovers: [String] { (try? library.space.fileSystem.list(library.space.recordingDirectory)) ?? [] }

    @Test("What is heard is kept with its words, which arrive as it goes, and nothing is left beside it")
    func records() async throws {
        let notebook = try await notebook()
        #expect(await recorder.start(in: notebook, language: "en-US"))
        #expect(recorder.session?.phase == .recording && recorder.session?.document == notebook)
        microphone.hear(1.2)
        try await waitUntil { recorder.words.lines == [Self.script[0]] }
        #expect(recorder.length > 1100 && recorder.length < 1250 && recorder.level > 0.3)
        microphone.hear(0.4)
        try await waitUntil { recorder.words.guess == "Next," }
        microphone.hear(0.6)
        await recorder.stop()
        #expect(recorder.session == nil && !microphone.isOn)
        await book.settled()
        let made = try #require(book.recordings(of: notebook).first)
        #expect(made.stretches.count == 1 && abs(made.length - 2200) < 60 && abs(made.began.timeIntervalSinceNow) < 60)
        #expect(made.transcript == Transcript(language: "en-US", lines: Self.script) && book.readings.isEmpty)
        let player = try AVAudioPlayer(contentsOf: book.audio(of: made, in: notebook))
        #expect(abs(player.duration - 2.2) < 0.2)
        #expect(leftovers.isEmpty && said.lines.isEmpty)
        #expect(await library.space.unfinishedRecording() == nil)
    }

    @Test("A pause leaves no silence and begins a stretch, and so does another microphone, of whatever shape")
    func pauses() async throws {
        let notebook = try await notebook()
        await recorder.start(in: notebook, language: nil)
        microphone.hear(1)
        await recorder.pause()
        #expect(recorder.session?.phase == .paused && !microphone.isOn)
        microphone.hear(1)
        try await Task.sleep(for: .milliseconds(300))
        await recorder.resume()
        microphone.hear(1, rate: 16_000, channels: 2)
        microphone.send.yield(.changed)
        try await waitUntil { microphone.starts == 3 && recorder.session?.phase == .recording }
        microphone.hear(1, rate: 48_000)
        await recorder.stop()
        let made = try #require(book.recordings(of: notebook).first)
        #expect(made.stretches.count == 3 && abs(made.length - 3000) < 100, "\(made.stretches)")
        #expect(zip(made.stretches, made.stretches.dropFirst()).allSatisfy { $0.start < $1.start })
        #expect(made.transcript == nil && book.readings.isEmpty, "no language, no words")
    }

    @Test("A call pauses it and the end of the call takes it up again; a pause the person made stays one")
    func isInterrupted() async throws {
        await recorder.start(in: try await notebook(), language: nil)
        microphone.hear(0.5)
        microphone.send.yield(.interrupted)
        try await waitUntil { recorder.session?.phase == .interrupted && !microphone.isOn }
        microphone.send.yield(.resumable)
        try await waitUntil { recorder.session?.phase == .recording && microphone.isOn }
        await recorder.pause()
        microphone.send.yield(.resumable)
        try await Task.sleep(for: .milliseconds(100))
        #expect(recorder.session?.phase == .paused)
        microphone.breaks(true)
        await recorder.resume()
        #expect(recorder.session?.phase == .paused && said.lines.count == 1)
        await recorder.stop()
        #expect(recorder.session == nil)
    }

    @Test("It asks for the microphone, says so when it can't have it, and a second start is no second recording")
    func refuses() async throws {
        let denied = try RecorderTests(speech: ScriptedSpeech([]), isAllowed: false)
        #expect(await !denied.recorder.start(in: try await denied.notebook(), language: "en-US"))
        #expect(denied.recorder.session == nil && denied.said.lines.count == 1 && denied.leftovers.isEmpty)
        let notebook = try await notebook()
        #expect(await recorder.start(in: notebook, language: "en-US"))
        #expect(await !recorder.start(in: notebook, language: "en-US"))
        // Too short to be meant.
        microphone.hear(0.1)
        await recorder.stop()
        #expect(book.recordings(of: notebook).isEmpty && leftovers.isEmpty)
    }

    @Test("What a crash cut off is kept when the app next opens, stretches and all, and read from its audio")
    func recovers() async throws {
        let notebook = try await notebook()
        await recorder.start(in: notebook, language: "en-US")
        microphone.hear(1)
        await recorder.pause()
        await recorder.resume()
        microphone.hear(1)
        // The app is gone here: nothing closed, nothing said.
        let next = RecordingBook(store: library.space, speech: ScriptedSpeech(Self.script))
        await Recorder(store: library.space, source: FakeMicrophone(), book: next).recover()
        await next.settled()
        let made = try #require(next.recordings(of: notebook).first)
        #expect(made.length > 1500 && made.length < 2300, "\(made.length)")
        #expect(made.transcript?.lines == Self.script)
        #expect(leftovers.isEmpty)
        #expect(await library.space.unfinishedRecording() == nil)
        await Recorder(store: library.space, source: FakeMicrophone(), book: next).recover()
        #expect(next.recordings(of: notebook).count == 1, "once")
    }

    @Test("A recording there is no room to save stays until there is, and none is made over it")
    func keepsWhatItCannotSave() async throws {
        let notebook = try await notebook()
        await recorder.start(in: notebook, language: nil)
        microphone.hear(1)
        // Where its audio would go can't be written.
        let blocked = library.space.assetURL(AssetRef(id: AssetID(), format: .m4a), of: notebook).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: blocked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("in the way".utf8).write(to: blocked)
        await recorder.stop()
        #expect(recorder.session == nil && said.lines.count == 1 && book.recordings(of: notebook).isEmpty)
        #expect(await !recorder.start(in: notebook, language: nil))
        #expect(said.lines.count == 2 && !leftovers.isEmpty)

        try FileManager.default.removeItem(at: blocked)
        #expect(await recorder.start(in: notebook, language: nil))
        #expect(book.recordings(of: notebook).count == 1)
        microphone.hear(1)
        await recorder.stop()
        #expect(book.recordings(of: notebook).count == 2 && leftovers.isEmpty)
    }

    @Test("One started while a crash's is being kept is another, and both are kept")
    func startsWhileRecovering() async throws {
        let notebook = try await notebook()
        await recorder.start(in: notebook, language: nil)
        microphone.hear(1)
        let heard = FakeMicrophone()
        let next = RecordingBook(store: library.space, speech: ScriptedSpeech([]))
        let again = Recorder(store: library.space, source: heard, book: next)
        async let recovered = again.recover()
        async let started = again.start(in: notebook, language: nil)
        #expect(await recovered)
        #expect(await started)
        heard.hear(1)
        await again.stop()
        #expect(next.recordings(of: notebook).count == 2 && leftovers.isEmpty)
    }

    @Test("It stops by itself at the longest a recording can be, and keeps what it has")
    func isFull() async throws {
        let short = try RecorderTests(speech: ScriptedSpeech([]), limit: 1000)
        let notebook = try await short.notebook()
        await short.recorder.start(in: notebook, language: nil)
        short.microphone.hear(2)
        try await waitUntil { short.recorder.session == nil }
        #expect(short.book.recordings(of: notebook).first.map { $0.length >= 1000 && $0.length < 1200 } == true)
        #expect(short.said.lines.count == 1)
    }

    @Test("Words that could not be read are said to have failed, the recording is kept, and they can be asked for again, in another language")
    func wordsFail() async throws {
        let mute = try RecorderTests(speech: ScriptedSpeech([], fails: true))
        let notebook = try await mute.notebook()
        await mute.recorder.start(in: notebook, language: "en-US")
        try await waitUntil { mute.recorder.words.state == .failed }
        mute.microphone.hear(1)
        await mute.recorder.stop()
        try await waitUntil { mute.book.readings.values.contains(.failed) }
        let made = try #require(mute.book.recordings(of: notebook).first)
        #expect(made.transcript == nil)

        let book = RecordingBook(store: mute.library.space, speech: ScriptedSpeech(Self.script))
        await book.load(notebook)
        book.read(made, in: notebook, as: "es-ES")
        await book.settled()
        #expect(book.recordings(of: notebook).first?.transcript == Transcript(language: "es-ES", lines: Self.script))
        await book.rename(made.id, "  Limits ", in: notebook)
        #expect(book.recordings(of: notebook).first?.name == "Limits")
        await book.rename(made.id, " ", in: notebook)
        #expect(book.recordings(of: notebook).first?.name == nil)
        await book.delete(made.id, in: notebook)
        #expect(book.recordings(of: notebook).isEmpty)
    }

    @Test("A recording plays, from where it is told to, at the speed it is told to")
    func plays() async throws {
        let notebook = try await notebook()
        await recorder.start(in: notebook, language: nil)
        microphone.hear(3)
        await recorder.stop()
        let made = try #require(book.recordings(of: notebook).first)
        let player = RecordingPlayer()
        player.open(made, in: notebook, audio: book.audio(of: made, in: notebook))
        #expect(player.item?.recording == made && player.time == 0 && !player.isPlaying)
        player.seek(to: 1500)
        #expect(abs(player.time - 1500) < 50)
        player.skip(-15)
        #expect(player.time == 0)
        player.setSpeed(1.5)
        player.open(made, in: notebook, audio: URL(fileURLWithPath: "/nowhere"))
        #expect(player.item?.recording == made && player.speed == 1.5, "the one open stays open")
        player.close()
        #expect(player.item == nil && player.time == 0)
    }
}
