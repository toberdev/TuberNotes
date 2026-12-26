import Foundation
import TNModel

/// A document's recordings: each an object under it, whose audio is one of
/// its assets (`Docs/Format.md`).
///
/// Each change is a patch of its own, and none goes through the open
/// notebook: a recording is made while the notebook is written in, and is
/// kept whether or not it is still open when the recording ends.
extension SpaceStore {
    /// A recording's record: everything about it that is set once.
    struct RecordingRecord: Codable, Equatable {
        let audio: AssetRef
        let stretches: [RecordingStretch]
    }

    /// A document's recordings, the oldest first, and those that do not
    /// read, each of which leaves the others be.
    package struct HeldRecordings: Sendable, Equatable {
        package var recordings: [Recording] = []
        package var faults: [RecordingID: FormatFault] = [:]
        package init() {}
    }

    package func recordings(of document: NotebookID) throws(FormatFault) -> HeldRecordings {
        var held = HeldRecordings()
        for node in try recordingNodes(of: document) where node.alive {
            do throws(FormatFault) {
                held.recordings.append(try Self.recording(node))
            } catch {
                held.faults[RecordingID(raw: node.id)] = error
            }
        }
        held.recordings.sort { ($0.began, $0.id.description) < ($1.began, $1.id.description) }
        return held
    }

    /// When each recording a document has began, and each it had that was
    /// deleted, in milliseconds since 1970: what says two of them are one.
    package func recordingStarts(of document: NotebookID) throws(FormatFault) -> Set<Int64> {
        Set(try recordingNodes(of: document).compactMap { node in
            node.fields[Field.recording].flatMap { try? Codecs.decodeStrict(RecordingRecord.self, from: $0) }?.stretches.first?.start
        })
    }

    private func recordingNodes(of document: NotebookID) throws(FormatFault) -> [SpaceNode] {
        do { return try space.tree(document.raw, includingDead: true, depth: 1).filter { $0.kind == Kind.recording } } catch { throw .space(error) }
    }

    private static func recording(_ node: SpaceNode) throws(FormatFault) -> Recording {
        guard let body = node.fields[Field.recording] else { throw .missingKey(Field.recording) }
        let record = try Codecs.decodeStrict(RecordingRecord.self, from: body)
        if let fault = Recording.fault(record.audio, record.stretches) { throw .corruptJSON(fault) }
        var transcript: Transcript?
        if let body = node.fields[Field.transcript] {
            transcript = try Codecs.decodeStrict(Transcript.self, from: body)
            if let fault = transcript?.fault { throw .corruptJSON(fault) }
        }
        return Recording(
            id: RecordingID(raw: node.id), audio: record.audio, stretches: record.stretches,
            name: node.fields[Field.name].map { String(decoding: $0, as: UTF8.self) }, transcript: transcript
        )
    }

    /// `recording` and its audio, kept with `document`, the audio first. False,
    /// with nothing kept, for a document deleted for good meanwhile.
    package func keep(_ recording: Recording, audio: Data, in document: NotebookID) throws(FormatFault) -> Bool {
        guard try root(of: document) != nil else { return false }
        try writeAsset(audio, recording.audio, of: document)
        let id = recording.id.raw
        do {
            let record = try Self.body(RecordingRecord(audio: recording.audio, stretches: recording.stretches))
            let transcript = try recording.transcript.map { transcript throws(SpaceFault) in try Self.body(transcript) }
            try space.commit(scope: document.raw) { sets in
                sets.kind(id, Kind.recording)
                sets.place(id, under: document.raw)
                sets.set(id, Field.recording, record)
                if let name = recording.name { sets.set(id, Field.name, Data(name.utf8)) }
                if let transcript { sets.set(id, Field.transcript, transcript) }
            }
        } catch {
            throw .space(error)
        }
        return true
    }

    /// Nothing is set for a recording that has gone.
    package func name(_ recording: RecordingID, _ name: String?, in document: NotebookID) throws(FormatFault) {
        try set(Field.name, name.map { Data($0.utf8) }, of: recording, in: document)
    }

    package func setTranscript(_ transcript: Transcript, of recording: RecordingID, in document: NotebookID) throws(FormatFault) {
        if let fault = transcript.fault { throw .invalidWrite(fault) }
        try set(Field.transcript, try Codecs.encode(transcript), of: recording, in: document)
    }

    private func set(_ field: String, _ value: Data?, of recording: RecordingID, in document: NotebookID) throws(FormatFault) {
        guard let node = try recordingNodes(of: document).first(where: { $0.id == recording.raw }), node.alive, node.fields[field] != value else { return }
        do { try space.commit(scope: document.raw) { sets in sets.set(recording.raw, field, value) } } catch { throw .space(error) }
    }

    /// The recording gone for good: it dies, its words and its name are
    /// cleared, and its audio is deleted. Nothing brings it back.
    package func delete(_ recording: RecordingID, in document: NotebookID) throws(FormatFault) {
        guard let node = try recordingNodes(of: document).first(where: { $0.id == recording.raw }), node.alive else { return }
        do {
            try space.commit(scope: document.raw) { sets in
                sets.alive(recording.raw, false)
                for field in [Field.name, Field.transcript] where node.fields[field] != nil { sets.set(recording.raw, field, nil) }
            }
        } catch {
            throw .space(error)
        }
        try clearDeletedAudio(of: document.raw)
    }

    /// The audio of the recordings deleted from `scope`, here or on another
    /// iPad, whether or not it is still here.
    package func deletedAudio(of scope: UUID) throws(FormatFault) -> Set<AssetRef> {
        guard scope != space.root else { return [] }
        return Set(try recordingNodes(of: NotebookID(raw: scope)).filter { !$0.alive }.compactMap { node in
            node.fields[Field.recording].flatMap { try? Codecs.decodeStrict(RecordingRecord.self, from: $0).audio }
        })
    }

    /// Takes away what `deletedAudio` names: after a delete, and after
    /// another iPad's came in.
    package func clearDeletedAudio(of scope: UUID) throws(FormatFault) {
        for audio in try deletedAudio(of: scope) {
            let url = assetURL(audio, of: NotebookID(raw: scope))
            do { if try fileSystem.exists(url) { try fileSystem.remove(url) } } catch { throw Self.ioFault(error) }
        }
    }

    /// A copied document's recordings, under identities of their own. Their
    /// audio is copied with its other assets. One that does not read is
    /// copied as it is held, as a page's layer is.
    package func copyRecordings(from source: NotebookID, to copy: NotebookID) throws(FormatFault) {
        let nodes = try recordingNodes(of: source).filter(\.alive)
        guard !nodes.isEmpty else { return }
        do {
            try space.commit(scope: copy.raw) { sets in
                for node in nodes {
                    let id = RecordingID().raw
                    sets.kind(id, Kind.recording)
                    sets.place(id, under: copy.raw)
                    for field in [Field.recording, Field.name, Field.transcript] {
                        if let value = node.fields[field] { sets.set(id, field, value) }
                    }
                }
            }
        } catch {
            throw .space(error)
        }
    }

    // MARK: The recording being made

    /// What is being recorded now, kept beside it so that a crash loses none
    /// of it: this device's alone, and nothing once the recording is kept.
    package struct UnfinishedRecording: Codable, Equatable, Sendable {
        /// Where in the audio a stretch begins and when that was, both in
        /// milliseconds.
        package struct Mark: Codable, Equatable, Sendable {
            package let at: Int
            package let start: Int64
            package init(at: Int, start: Int64) {
                self.at = at
                self.start = start
            }
        }

        package let id: RecordingID
        package let document: NotebookID
        package let language: String?
        package var marks: [Mark]

        package init(id: RecordingID, document: NotebookID, language: String?, marks: [Mark]) {
            self.id = id
            self.document = document
            self.language = language
            self.marks = marks
        }

        /// The stretches of audio `length` long. A mark nothing was recorded
        /// after is no stretch.
        package func stretches(length: Int) -> [RecordingStretch] {
            let ends = marks.dropFirst().map(\.at) + [length]
            return zip(marks, ends).compactMap { mark, end in
                let length = min(end, length) - mark.at
                return length > 0 ? RecordingStretch(start: mark.start, length: length) : nil
            }
        }
    }

    private static var unfinishedKey: String { "recording" }

    package func unfinishedRecording() -> UnfinishedRecording? {
        localValue(Self.unfinishedKey).flatMap { try? Codecs.decodeStrict(UnfinishedRecording.self, from: $0) }
    }

    package func setUnfinishedRecording(_ recording: UnfinishedRecording?) throws(FormatFault) {
        try setLocalValue(try recording.map { value throws(FormatFault) in try Codecs.encode(value) }, for: Self.unfinishedKey)
    }

    /// Where a recording's audio is while it is being made: beside the
    /// assets and not among them, since nothing names it yet.
    package nonisolated var recordingDirectory: URL { base.appendingPathComponent("Recording", isDirectory: true) }

    package func makeRecordingDirectory() throws(FormatFault) {
        do { try fileSystem.createDirectory(recordingDirectory) } catch { throw Self.ioFault(error) }
    }

    /// Whatever is in it, gone.
    package func clearRecordingDirectory() {
        for name in (try? fileSystem.list(recordingDirectory)) ?? [] {
            try? fileSystem.remove(recordingDirectory.appendingPathComponent(name))
        }
    }
}
