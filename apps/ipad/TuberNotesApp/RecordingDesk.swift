import Foundation
import Observation
import TNEditor
import TNFormat
import TNLibrary
import TNModel
import TNRecording

/// What the app keeps about recording, as `tn.recording` holds it.
struct RecordingOptions: Codable, Equatable, Sendable {
    /// What a new recording's words are read as, a BCP 47 tag. Nil until the
    /// person chooses, which is the iPad's own language.
    var language: String?
}

/// Everything about recordings the screens reach: the one being made, the
/// ones a document has, the one being listened to, and the language words
/// are read as.
@MainActor @Observable
final class RecordingDesk {
    let book: RecordingBook
    let recorder: Recorder
    let player = RecordingPlayer()

    struct Language: Identifiable, Equatable {
        /// Its BCP 47 tag.
        let id: String
        let name: String
    }

    /// What words can be read as on this iPad, by name.
    private(set) var languages: [Language] = []
    /// The one a recording started now is read as. Nil where nothing reads
    /// words, and until it is known.
    private(set) var language: String?
    private(set) var options: RecordingOptions

    /// What could not be done, for the person.
    @ObservationIgnored var say: (String) -> Void = { _ in }
    @ObservationIgnored private let store = PreferenceDefaults<RecordingOptions>(key: "tn.recording", .standard)
    @ObservationIgnored private let speech: any SpeechReading
    @ObservationIgnored private var learning: Task<Void, Never>?

    init(space: SpaceStore) {
        let (source, speech) = Self.world()
        self.speech = speech
        options = store.load() ?? RecordingOptions()
        book = RecordingBook(store: space, speech: speech)
        recorder = Recorder(store: space, source: source, book: book)
        book.say = { [weak self] in self?.say($0) }
        recorder.say = { [weak self] in self?.say($0) }
        player.say = { [weak self] in self?.say($0) }
        learning = Task { await self.learnLanguages() }
        Task { await recorder.recover() }
    }

    private func learnLanguages() async {
        languages = await speech.languages().map { Language(id: $0, name: Self.name(of: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        await settleLanguage()
    }

    private func settleLanguage() async {
        let chosen = options.language.map(Locale.init(identifier:))
        for locale in [chosen].compactMap(\.self) + Locale.preferredLanguages.map(Locale.init(identifier:)) + [Locale.current] {
            if let match = await speech.language(matching: locale) {
                language = match
                return
            }
        }
        language = nil
    }

    /// Whether `document` has recordings, or one is being made in it.
    func presence(in document: NotebookID) -> Presence {
        if recorder.session?.document == document || !book.recordings(of: document).isEmpty { return .present }
        return book.held[document] == nil ? .unknown : .absent
    }

    static func name(of language: String) -> String { Locale.current.localizedString(forIdentifier: language) ?? language }

    func choose(_ options: RecordingOptions) {
        self.options = options
        store.save(options)
        learning = Task { await self.settleLanguage() }
    }

    /// Starts one in `document`. What was playing stops: it would be heard.
    @discardableResult
    func record(in document: NotebookID) async -> Bool {
        player.close()
        await learning?.value
        return await recorder.start(in: document, language: language)
    }

    #if DEBUG
    /// `-TNRecording <file>`: what the file has in it is heard in place of
    /// the microphone, and a script read in place of the recognizer, which
    /// the simulator has none of.
    private static func world() -> (any AudioSource, any SpeechReading) {
        guard let file = LaunchScene.current.recording else { return (Microphone(), SystemSpeech()) }
        return (PlayedFile(URL(fileURLWithPath: file)), ScriptedSpeech(script))
    }

    /// What `say` makes of the words the screenshots' file is spoken from.
    private static let script = [
        TranscriptLine(start: 0, end: 2040, text: "Today we are looking at limits."),
        TranscriptLine(start: 2040, end: 6060, text: "A limit describes what a function approaches as the input gets close to a value."),
        TranscriptLine(start: 7680, end: 12960, text: "Next, continuity. A function is continuous when the limit equals the value at that point."),
        TranscriptLine(start: 13320, end: 16440, text: "Homework is problems one through twelve, due on Friday."),
        // A longer file goes on a line a second, past the pane's foot.
    ] + (1...150).map { TranscriptLine(start: 16_000 + $0 * 1000, end: 16_900 + $0 * 1000, text: "Problem \($0) is on the board.") }
    #else
    private static func world() -> (any AudioSource, any SpeechReading) { (Microphone(), SystemSpeech()) }
    #endif
}

/// How a recording and a place in one are written.
enum RecordingWords {
    /// `0:07`, `12:34`, `1:02:03`.
    static func time(_ milliseconds: Int) -> String {
        let seconds = max(milliseconds, 0) / 1000
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        let end = String(format: "%02d", seconds % 60)
        return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(end)" : "\(minutes):\(end)"
    }

    static func moment(_ date: Date) -> String {
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        let day = Date.FormatStyle().month(.abbreviated).day()
        return date.formatted((isThisYear ? day : day.year()).hour().minute())
    }

    /// Its name, or when it began.
    static func title(_ recording: Recording) -> String { recording.name ?? moment(recording.began) }

    /// Under its title: when it began, unless the title says so, and how
    /// long it is.
    static func detail(_ recording: Recording) -> String {
        let length = time(recording.length)
        return recording.name == nil ? length : "\(moment(recording.began)) · \(length)"
    }
}
