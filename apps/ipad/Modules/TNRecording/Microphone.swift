import AVFoundation
import Foundation

/// Where the sound comes from.
package protocol AudioSource: Sendable {
    /// Whether the person lets it be heard, asked of them the first time.
    func isAllowed() async -> Bool
    /// Hands `take` what is heard, a piece at a time, on a thread of its own,
    /// until `stop`. Started again after one, it goes on.
    func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void) async throws
    func stop() async
    var events: AsyncStream<AudioSourceEvent> { get }
}

package enum AudioSourceEvent: Sendable, Equatable {
    /// A call, or another app that took the microphone. It hears nothing.
    case interrupted
    /// Over, and the system would have it go on.
    case resumable
    /// Another microphone, plugged in or taken out: it must be started again.
    case changed
}

/// The iPad's microphone, or the one plugged into it.
package actor Microphone: AudioSource {
    package nonisolated let events: AsyncStream<AudioSourceEvent>
    private let toEvents: AsyncStream<AudioSourceEvent>.Continuation
    private var engine: AVAudioEngine?
    private var observers: [any NSObjectProtocol] = []

    package init() {
        (events, toEvents) = AsyncStream.makeStream()
    }

    package nonisolated func isAllowed() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    package func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        silence()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
        // The Pencil's clicks go on while it records.
        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecordingFault.audio("there is no microphone") }
        // Its own closure, so it is not taken for this actor's.
        let tap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in take(buffer) }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format, block: tap)
        engine.prepare()
        try engine.start()
        self.engine = engine
        observe(engine)
    }

    package func stop() {
        silence()
        // What this app silenced may play again.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func silence() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func observe(_ engine: AVAudioEngine) {
        let toEvents = toEvents
        func on(_ name: Notification.Name, _ object: AnyObject?, _ event: @escaping @Sendable (Notification) -> AudioSourceEvent?) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { note in
                if let event = event(note) { toEvents.yield(event) }
            })
        }
        on(AVAudioSession.interruptionNotification, AVAudioSession.sharedInstance()) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return nil }
            if AVAudioSession.InterruptionType(rawValue: raw) == .began { return .interrupted }
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            return options.contains(.shouldResume) ? .resumable : nil
        }
        on(.AVAudioEngineConfigurationChange, engine) { _ in .changed }
        on(AVAudioSession.mediaServicesWereResetNotification, nil) { _ in .changed }
    }
}

#if DEBUG
/// A file heard as if it were said now, for a screenshot and for a test: the
/// simulator has no microphone of its own to rely on.
package actor PlayedFile: AudioSource {
    package nonisolated let events: AsyncStream<AudioSourceEvent>
    package nonisolated let toEvents: AsyncStream<AudioSourceEvent>.Continuation
    private let url: URL
    private let speed: Double
    private var file: AVAudioFile?
    private var playing: Task<Void, Never>?
    private let allows: Bool

    /// At `speed` times as fast as it was said.
    package init(_ url: URL, speed: Double = 1, allows: Bool = true) {
        self.url = url
        self.speed = speed
        self.allows = allows
        (events, toEvents) = AsyncStream.makeStream()
    }

    package nonisolated func isAllowed() async -> Bool { allows }

    package func start(_ take: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        playing?.cancel()
        let file = try file ?? AudioFile.reading(url)
        self.file = file
        playing = Task {
            while !Task.isCancelled, file.framePosition < file.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096),
                      (try? file.read(into: buffer, frameCount: 4096)) != nil
                else { return }
                take(buffer)
                try? await Task.sleep(for: .seconds(Double(buffer.frameLength) / file.processingFormat.sampleRate / speed))
            }
        }
    }

    /// Whether everything in the file has been heard.
    package var isOver: Bool { file.map { $0.framePosition >= $0.length } ?? false }

    package func stop() { playing?.cancel() }
}
#endif
