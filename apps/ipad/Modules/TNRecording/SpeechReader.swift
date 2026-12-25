import AVFoundation
import CoreMedia
import Foundation
import Speech
import TNModel

/// Sound with words in it: as it is heard, or a recording that was kept.
package enum SpeechSound: Sendable {
    case live(AsyncStream<AnalyzerInput>)
    case file(URL)
}

package enum SpeechEvent: Sendable, Equatable {
    /// The language is being downloaded, so much of it so far.
    case downloading(Double)
    /// What the line being said looks like so far.
    case guess(String)
    case line(TranscriptLine)
}

/// Whatever reads the words in sound.
package protocol SpeechReading: Sendable {
    /// What it reads, as BCP 47 tags.
    func languages() async -> [String]
    /// The one of them nearest `locale`.
    func language(matching locale: Locale) async -> String?
    /// Ends when the sound has.
    func read(_ sound: SpeechSound, in language: String) -> AsyncThrowingStream<SpeechEvent, any Error>
}

/// The recognizer that comes with the system. It runs on the iPad, and what
/// is said goes nowhere. An iPad that can't run its newest one has the one
/// behind dictation.
package struct SystemSpeech: SpeechReading {
    package init() {}

    package func languages() async -> [String] {
        let locales = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : await DictationTranscriber.supportedLocales
        return locales.map { $0.identifier(.bcp47) }
    }

    package func language(matching locale: Locale) async -> String? {
        let nearest = SpeechTranscriber.isAvailable
            ? await SpeechTranscriber.supportedLocale(equivalentTo: locale) : await DictationTranscriber.supportedLocale(equivalentTo: locale)
        return nearest?.identifier(.bcp47)
    }

    package func read(_ sound: SpeechSound, in language: String) -> AsyncThrowingStream<SpeechEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Self.read(sound, in: Locale(identifier: language), continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private typealias Events = AsyncThrowingStream<SpeechEvent, any Error>.Continuation

    private static func read(_ sound: SpeechSound, in asked: Locale, _ events: Events) async throws {
        let isLive = if case .live = sound { true } else { false }
        if SpeechTranscriber.isAvailable {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: asked) else { throw RecordingFault.language(asked.identifier) }
            try await run(SpeechTranscriber(locale: locale, preset: isLive ? .progressiveTranscription : .transcription), locale, sound, events) { $0.text }
        } else {
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: asked) else { throw RecordingFault.language(asked.identifier) }
            try await run(DictationTranscriber(locale: locale, preset: isLive ? .progressiveLongDictation : .longDictation), locale, sound, events) { $0.text }
        }
    }

    private static func run<Module: SpeechModule>(
        _ module: Module, _ locale: Locale, _ sound: SpeechSound, _ events: Events, _ text: @escaping @Sendable (Module.Result) -> AttributedString
    ) async throws {
        try await install(module, locale, events)
        let analyzer = SpeechAnalyzer(modules: [module])
        let wanted = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module], considering: AudioCapture.speech)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for try await result in module.results {
                    let words = String(text(result).characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard result.isFinal else {
                        events.yield(.guess(words))
                        continue
                    }
                    events.yield(.guess(""))
                    guard !words.isEmpty else { continue }
                    let start = max(0, milliseconds(result.range.start))
                    events.yield(.line(TranscriptLine(start: start, end: max(start, milliseconds(result.range.end)), text: words)))
                }
            }
            group.addTask {
                let last: CMTime? = switch sound {
                case .live(let stream): try await analyzer.analyzeSequence(Converted(stream, to: wanted))
                case .file(let url): try await analyzer.analyzeSequence(from: AudioFile.reading(url))
                }
                if let last { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
            }
            try await group.waitForAll()
        }
    }

    private static func milliseconds(_ time: CMTime) -> Int { time.isNumeric ? Int((time.seconds * 1000).rounded()) : 0 }

    /// The language's model, which the system downloads once for every app
    /// and keeps for as long as an app has it reserved.
    private static func install(_ module: any SpeechModule, _ locale: Locale, _ events: Events) async throws {
        let reserved = await AssetInventory.reservedLocales
        if !reserved.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }), reserved.count >= AssetInventory.maximumReservedLocales,
           let oldest = reserved.first {
            await AssetInventory.release(reservedLocale: oldest)
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
        let progress = request.progress
        let watching = Task {
            while !Task.isCancelled {
                events.yield(.downloading(progress.fractionCompleted))
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        defer { watching.cancel() }
        try await request.downloadAndInstall()
        events.yield(.downloading(1))
    }

    /// The live sound in the format the recognizer asked for, when that is
    /// not the one it is caught in.
    private struct Converted: AsyncSequence, Sendable {
        let stream: AsyncStream<AnalyzerInput>
        let conversion: AVAudioFormat?

        init(_ stream: AsyncStream<AnalyzerInput>, to wanted: AVAudioFormat?) {
            self.stream = stream
            conversion = wanted == AudioCapture.speech ? nil : wanted
        }

        func makeAsyncIterator() -> Iterator {
            Iterator(base: stream.makeAsyncIterator(), conversion: conversion.flatMap { try? AudioConversion(from: AudioCapture.speech, to: $0) })
        }

        struct Iterator: AsyncIteratorProtocol {
            var base: AsyncStream<AnalyzerInput>.Iterator
            let conversion: AudioConversion?

            mutating func next() async -> AnalyzerInput? {
                while let input = await base.next() {
                    guard let conversion else { return input }
                    if let made = try? conversion.convert(input.buffer) { return AnalyzerInput(buffer: made) }
                }
                return nil
            }
        }
    }
}

#if DEBUG
/// Says a script as if it had heard it, for a screenshot and for a test: the
/// simulator has no recognizer.
package struct ScriptedSpeech: SpeechReading {
    package let lines: [TranscriptLine]
    /// The languages it answers to, and an error in place of the script.
    package let tags: [String]
    package let fails: Bool

    package init(_ lines: [TranscriptLine], tags: [String] = ["en-US", "es-ES", "fr-FR"], fails: Bool = false) {
        self.lines = lines
        self.tags = tags
        self.fails = fails
    }

    package func languages() async -> [String] { tags }
    package func language(matching locale: Locale) async -> String? {
        tags.first { $0 == locale.identifier(.bcp47) } ?? tags.first { Locale(identifier: $0).language.languageCode == locale.language.languageCode }
    }

    package func read(_ sound: SpeechSound, in language: String) -> AsyncThrowingStream<SpeechEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                if fails { return continuation.finish(throwing: RecordingFault.language(language)) }
                var heard = 0.0
                var left = lines[...]
                func say(until time: Int) {
                    while let line = left.first, line.end <= time {
                        continuation.yield(.guess(""))
                        continuation.yield(.line(line))
                        left.removeFirst()
                    }
                    guard let line = left.first, line.start < time else { return }
                    let words = line.text.split(separator: " ")
                    let said = words.count * (time - line.start) / max(line.end - line.start, 1)
                    if said > 0 { continuation.yield(.guess(words.prefix(said).joined(separator: " "))) }
                }
                if case .live(let stream) = sound {
                    for await input in stream {
                        heard += Double(input.buffer.frameLength) / input.buffer.format.sampleRate * 1000
                        say(until: Int(heard))
                    }
                } else {
                    heard = .greatestFiniteMagnitude / 2
                }
                say(until: heard > 1e12 ? .max : Int(heard) + 500)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
