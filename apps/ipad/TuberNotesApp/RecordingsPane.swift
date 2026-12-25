import SwiftUI
import TNModel
import TNRecording
import UIKit

/// A document's recordings, in the sidebar its pages are in: a list of them,
/// what is being said while one is made, and one with its words, to play
/// from any of them.
struct RecordingsPane: View {
    let document: NotebookID
    /// Under the last row, for the home indicator.
    let bottom: CGFloat

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = Shown.list
    @State private var renaming: Recording?
    @State private var name = ""
    @State private var deleting: Recording?

    private enum Shown: Equatable {
        case list, live
        case recording(RecordingID)
    }

    private var desk: RecordingDesk { workspace.recordings }
    private var recordings: [Recording] { desk.book.recordings(of: document) }
    /// The one being made, when it is this document's.
    private var session: Recorder.Session? { desk.recorder.session.flatMap { $0.document == document ? $0 : nil } }

    var body: some View {
        ZStack {
            switch shown {
            case .list: list.transition(slide(from: .leading))
            case .live: live.transition(slide(from: .trailing))
            case .recording(let id):
                if let recording = recordings.first(where: { $0.id == id }) {
                    RecordingPage(
                        recording: recording, document: document, bottom: bottom, back: { shown = .list },
                        rename: { beginRenaming(recording) }, delete: { deleting = recording }
                    )
                    .transition(slide(from: .trailing))
                } else {
                    // Being kept: its words are where they were.
                    Color.clear
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: shown)
        .task(id: document) { await desk.book.load(document) }
        .onChange(of: session?.id, initial: true) { old, new in
            if new != nil { shown = .live } else if let old, shown == .live { shown = .recording(old) }
        }
        .onChange(of: recordings.map(\.id)) { _, ids in
            if case .recording(let id) = shown, !ids.contains(id) { shown = .list }
        }
        .alert("Rename recording", isPresented: isUp($renaming), presenting: renaming) { recording in
            TextField("Name", text: $name, prompt: Text(RecordingWords.moment(recording.began)))
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await desk.book.rename(recording.id, name, in: document) } }
        }
        .alert(deleting.map { "Delete \(RecordingWords.title($0))?" } ?? "", isPresented: isUp($deleting), presenting: deleting) { recording in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete(recording) }
        } message: { _ in
            Text("Its audio and transcript are deleted too. This can't be undone.")
        }
    }

    /// The notebook is open to read only, and its recordings are part of it.
    private var isReading: Bool { workspace.isReading(document) }

    private func isUp(_ recording: Binding<Recording?>) -> Binding<Bool> {
        Binding(get: { recording.wrappedValue != nil }, set: { if !$0 { recording.wrappedValue = nil } })
    }

    private func slide(from edge: Edge) -> AnyTransition { reduceMotion ? .opacity : .move(edge: edge) }

    private func beginRenaming(_ recording: Recording) {
        name = recording.name ?? ""
        renaming = recording
    }

    private func delete(_ recording: Recording) {
        if desk.player.item?.recording.id == recording.id { desk.player.close() }
        Task { await desk.book.delete(recording.id, in: document) }
    }

    // MARK: The list

    private var list: some View {
        ScrollView {
            VStack(spacing: Spacing.m) {
                if session != nil {
                    LibraryTray { LibraryTrayCard { liveRow } }
                } else {
                    VStack(spacing: Spacing.xs) {
                        LibraryActionButton(
                            title: "Record", icon: .microphone, isEnabled: desk.recorder.session == nil && !isReading, fillsWidth: true
                        ) { Task { await desk.record(in: document) } }
                        LanguageMenu()
                    }
                }
                if recordings.isEmpty {
                    if session == nil { MacaronHeading(text: "No recordings").padding(.top, Spacing.xl) }
                } else {
                    LibraryTray {
                        LibraryTrayCard {
                            ForEach(Array(recordings.reversed().enumerated()), id: \.element.id) { index, recording in
                                row(recording, isFirst: index == 0)
                            }
                        }
                    }
                }
            }
            .padding(Spacing.m)
            .padding(.bottom, bottom)
        }
        .scrollIndicators(.hidden)
    }

    private var liveRow: some View {
        Button { shown = .live } label: {
            LibraryTrayRow(isFirst: true) {
                RecordingDot(isOn: session?.phase == .recording)
                Text(session?.phase == .recording ? "Recording" : "Paused")
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                Spacer(minLength: 0)
                chevron
            }
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
    }

    private func row(_ recording: Recording, isFirst: Bool) -> some View {
        Button { shown = .recording(recording.id) } label: {
            LibraryTrayRow(isFirst: isFirst) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(RecordingWords.title(recording))
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                    Text(RecordingWords.detail(recording))
                        .font(Macaron.body(.caption).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(1)
                }
                .padding(.vertical, Spacing.s)
                Spacer(minLength: 0)
                if let reading = desk.book.readings[recording.id], reading != .failed { ProgressView().controlSize(.small) }
                chevron
            }
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
        .contextMenu {
            Button("Rename", icon: .rename) { beginRenaming(recording) }.disabled(isReading)
            ShareRecording(recording: recording, audio: desk.book.audio(of: recording, in: document))
            Button("Delete", icon: .trash, role: .destructive) { deleting = recording }.disabled(isReading)
        }
    }

    private var chevron: some View {
        IconView(.chevronRight)
            .font(Macaron.title(.caption))
            .foregroundStyle(theme.faint.color)
            .accessibilityHidden(true)
    }

    // MARK: What is being said

    private var live: some View {
        let words = desk.recorder.words
        return VStack(spacing: 0) {
            RecordingHeader(title: session?.phase == .paused || session?.phase == .interrupted ? "Paused" : "Recording", back: { shown = .list }) {}
            // Clear of the capsule that stops it.
            LiveTranscript(words: words, note: state(of: words), foot: bottom + GlassMetrics.editor.capsule + Spacing.xl)
        }
    }

    private func state(of words: Recorder.Words) -> String {
        guard let language = session?.language else { return "This iPad can't transcribe recordings." }
        switch words.state {
        case .listening: return "Listening"
        case .downloading(let done):
            return "Downloading \(RecordingDesk.name(of: language)), \(Int(done * 100))%. The words appear once it's here."
        case .failed: return "The words will be read when you stop."
        }
    }
}

/// *Share* in a recording's menu: its audio, under the recording's own name.
private struct ShareRecording: View {
    let recording: Recording
    let audio: URL

    var body: some View {
        let title = RecordingWords.title(recording)
        ShareLink(item: SharedAudio(audio: audio, name: title), preview: SharePreview(title)) { Label("Share", icon: .share) }
    }
}

/// The words as they are said. The newest stay in view until the person
/// scrolls up to read back, and then nothing moves under them; the end, or
/// the button to it, takes up with the newest again.
private struct LiveTranscript: View {
    let words: Recorder.Words
    let note: String
    /// The room under the words.
    let foot: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var following = TranscriptFollowing()
    /// A finger is moving the words, so nothing else does.
    @State private var isTouched = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ForEach(Array(words.lines.enumerated()), id: \.offset) { _, line in
                    TranscriptRow(time: line.start, text: line.text)
                }
                if !words.guess.isEmpty {
                    TranscriptRow(time: nil, text: words.guess, isGuess: true)
                } else if words.lines.isEmpty || words.state != .listening {
                    RecordingNote(text: note)
                }
            }
            .padding(.horizontal, Spacing.s)
            .padding(.bottom, foot)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .defaultScrollAnchor(following.isOn && !isTouched ? .bottom : .top, for: .sizeChanges)
        .onScrollGeometryChange(for: TranscriptFollowing.Place.self) { scroll in
            .init(offset: scroll.contentOffset.y, viewport: scroll.containerSize.height, content: scroll.contentSize.height)
        } action: { old, new in
            var next = following
            next.moved(from: old, to: new)
            guard next != following else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) { following = next }
        }
        .onScrollPhaseChange { _, phase in
            isTouched = phase == .tracking || phase == .interacting
            // What was said under the finger is under the edge.
            if phase == .idle, following.isOn { position.scrollTo(edge: .bottom) }
        }
        .onChange(of: words) {
            if following.isOn, !isTouched { position.scrollTo(edge: .bottom) }
        }
        .overlay(alignment: .bottom) {
            if !following.isOn {
                ScrollToEndButton(name: "Go to the latest words") {
                    withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
                        following.resume()
                        position.scrollTo(edge: .bottom)
                    }
                }
                .padding(.bottom, foot - Spacing.s)
                .transition(.appear(reduced: reduceMotion))
            }
        }
    }
}

/// Whether a live transcript keeps to its newest words. Words arriving never
/// change it, only where the person scrolls to.
struct TranscriptFollowing: Equatable {
    struct Place: Equatable {
        let offset, viewport, content: CGFloat

        /// Within a line of the end.
        var isAtEnd: Bool { offset + viewport >= content - 24 }
    }

    private(set) var isOn = true

    mutating func moved(from old: Place, to new: Place) {
        if new.isAtEnd {
            isOn = true
        } else if new.offset < old.offset, new.viewport == old.viewport {
            // Only a person scrolls up: the words push down, and turning the
            // iPad changes the room there is.
            isOn = false
        }
    }

    mutating func resume() { isOn = true }
}

/// What words are read as, for the next recording.
private struct LanguageMenu: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    var body: some View {
        let desk = workspace.recordings
        if let language = desk.language {
            Menu {
                Picker("Transcript language", selection: Binding(get: { language }, set: { desk.choose(RecordingOptions(language: $0)) })) {
                    ForEach(desk.languages) { Text($0.name).tag($0.id) }
                }
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(RecordingDesk.name(of: language)).font(Macaron.body(.footnote))
                    IconView(.choose).font(Macaron.body(.caption2))
                }
                .foregroundStyle(theme.muted.color)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Transcript language")
            .accessibilityValue(RecordingDesk.name(of: language))
        }
    }
}

/// The way back, what is shown, and what can be done to it.
private struct RecordingHeader<Trailing: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: 0) {
            GlassButton(name: "All recordings", icon: .chevronLeft, action: back)
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
            Spacer(minLength: Spacing.s)
            trailing()
        }
        .environment(\.glassMetrics, .editor)
        .padding(.trailing, Spacing.xs)
    }
}

private struct RecordingNote: View {
    let text: String

    var body: some View {
        MacaronNote(text: text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.s)
    }
}

/// One line of a transcript, its time over it. The line being said, or
/// heard back, stands on a wash.
private struct TranscriptRow: View {
    let time: Int?
    let text: String
    var isGuess = false
    var isCurrent = false
    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            if let time {
                Text(RecordingWords.time(time))
                    .font(Macaron.body(.caption).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
            }
            Text(text)
                .font(Macaron.body(.subheadline))
                .foregroundStyle((isGuess ? theme.muted : theme.text).color)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Spacing.s)
        .background {
            RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                .fill(isCurrent ? theme.segment.color : .clear)
        }
        .contentShape(.rect)
    }
}

/// One recording: its words, any of which plays from there, and at the foot
/// what plays it.
private struct RecordingPage: View {
    let recording: Recording
    let document: NotebookID
    let bottom: CGFloat
    let back: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    /// Where the thumb is held, while it is.
    @State private var held: Double?

    private var desk: RecordingDesk { workspace.recordings }
    private var player: RecordingPlayer { desk.player }

    var body: some View {
        VStack(spacing: 0) {
            RecordingHeader(title: RecordingWords.title(recording), back: back) { menu }
            words
            controls
        }
        .onAppear { player.open(recording, in: document, audio: desk.book.audio(of: recording, in: document)) }
        // One never played has nothing to go on with.
        .onDisappear { if !player.isPlaying, player.item?.recording.id == recording.id { player.close() } }
    }

    private var menu: some View {
        Menu {
            Button("Rename", icon: .rename, action: rename).disabled(workspace.isReading(document))
            ShareRecording(recording: recording, audio: desk.book.audio(of: recording, in: document))
            if let transcript = recording.transcript, !transcript.lines.isEmpty {
                Button("Copy transcript", icon: .copy) { UIPasteboard.general.string = transcript.text }
            }
            if desk.language != nil, desk.book.readings[recording.id] == nil {
                Menu {
                    ForEach(desk.languages) { language in
                        Button(language.name) { desk.book.read(recording, in: document, as: language.id) }
                    }
                } label: {
                    Label(recording.transcript == nil ? "Transcribe" : "Transcribe again", icon: .quote)
                }
                .disabled(workspace.isReading(document))
            }
            Button("Delete", icon: .trash, role: .destructive, action: delete).disabled(workspace.isReading(document))
        } label: {
            IconView(.more)
                .font(GlassMetrics.editor.icon)
                .foregroundStyle(theme.text.color)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More")
    }

    // MARK: Its words

    private var words: some View {
        // The line being heard, four times a second, and only while it plays.
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying)) { _ in
            let lines = desk.book.partial[recording.id] ?? recording.transcript?.lines ?? []
            TranscriptLines(lines: lines, current: current(in: lines), note: note) { line in
                player.seek(to: line.start)
                player.play()
            }
        }
    }

    private func current(in lines: [TranscriptLine]) -> Int? {
        guard player.isPlaying || player.time > 0 else { return nil }
        return Transcript(language: "", lines: lines).line(at: player.time)
    }

    /// The words, the line being played kept in the middle until the person
    /// scrolls away to read something else, and again once they have it back
    /// in sight, tap a line, or press the arrow.
    private struct TranscriptLines: View {
        let lines: [TranscriptLine]
        let current: Int?
        let note: AnyView?
        let choose: (TranscriptLine) -> Void

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isFollowing = true
        /// The words are being scrolled, or coming to rest.
        @State private var isMoving = false
        /// The lines in sight.
        @State private var seen: [Int] = []

        var body: some View {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.xxs) {
                        if let note { note }
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Button {
                                isFollowing = true
                                choose(line)
                            } label: { TranscriptRow(time: line.start, text: line.text, isCurrent: index == current) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Plays from here")
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, Spacing.s)
                    .padding(.bottom, Spacing.m)
                }
                .scrollIndicators(.hidden)
                .onScrollTargetVisibilityChange(idType: Int.self) { seen = $0 }
                .onScrollPhaseChange { _, phase in
                    isMoving = phase != .idle && phase != .animating
                    if phase == .interacting { follow(false) }
                    if phase == .idle, let current, seen.contains(current) { follow(true) }
                }
                .onChange(of: current) { old, new in
                    // A jump is the person's, on the slider or a button.
                    if !isMoving, let old, let new, abs(new - old) > 1 { follow(true) }
                    if isFollowing { go(to: new, in: reader) }
                }
                .overlay(alignment: .bottom) {
                    if !isFollowing, let current, !seen.contains(current) {
                        ScrollToEndButton(name: "Go to the words being played", pointsUp: seen.min().map { current < $0 } ?? false) {
                            follow(true)
                            go(to: current, in: reader)
                        }
                        .padding(.bottom, Spacing.s)
                        .transition(.appear(reduced: reduceMotion))
                    }
                }
                .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: isFollowing)
            }
        }

        private func follow(_ isOn: Bool) {
            if isFollowing != isOn { isFollowing = isOn }
        }

        private func go(to line: Int?, in reader: ScrollViewProxy) {
            guard let line else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { reader.scrollTo(line, anchor: .center) }
        }
    }

    /// What stands in for words there are none of.
    private var note: AnyView? {
        switch desk.book.readings[recording.id] {
        case .waiting, .reading: return progress("Transcribing")
        case .downloading(let done): return progress("Downloading the language, \(Int(done * 100))%")
        case .failed: return offer("The recording couldn't be transcribed.", "Try again")
        case nil:
            guard let transcript = recording.transcript else { return offer(nil, "Transcribe") }
            return transcript.lines.isEmpty ? AnyView(RecordingNote(text: "No speech")) : nil
        }
    }

    private func progress(_ text: String) -> AnyView {
        AnyView(HStack(spacing: Spacing.s) {
            ProgressView().controlSize(.small)
            MacaronNote(text: text)
        }.padding(Spacing.s))
    }

    private func offer(_ text: String?, _ title: String) -> AnyView? {
        guard let language = desk.language, !workspace.isReading(document) else { return text.map { AnyView(RecordingNote(text: $0)) } }
        return AnyView(VStack(alignment: .leading, spacing: Spacing.s) {
            if let text { MacaronNote(text: text) }
            LibraryActionButton(title: title, isPrimary: false) { desk.book.read(recording, in: document, as: language) }
        }.padding(Spacing.s))
    }

    // MARK: Playing it

    private var controls: some View {
        VStack(spacing: 0) {
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !player.isPlaying)) { _ in
                let time = held ?? Double(player.time)
                VStack(spacing: 0) {
                    Slider(value: Binding(get: { time }, set: { held = $0 }), in: 0...Double(max(recording.length, 1))) { isHeld in
                        guard !isHeld, let held else { return }
                        player.seek(to: Int(held))
                        self.held = nil
                    }
                    .tint(theme.text.color)
                    .accessibilityLabel("Place in the recording")
                    .accessibilityValue(RecordingWords.time(Int(time)))
                    HStack {
                        Text(RecordingWords.time(Int(time)))
                        Spacer()
                        Text(RecordingWords.time(recording.length))
                    }
                    .font(Macaron.body(.caption).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .accessibilityHidden(true)
                }
            }
            HStack(spacing: 0) {
                speed.frame(maxWidth: .infinity, alignment: .leading)
                GlassButton(name: "Back 15 seconds", icon: .back15) { player.skip(-15) }
                Button { player.isPlaying ? player.pause() : player.play() } label: {
                    IconView(player.isPlaying ? .pause : .play)
                        .font(Macaron.title(.title2))
                        .foregroundStyle(theme.text.color)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 56, height: 56)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                GlassButton(name: "Forward 15 seconds", icon: .forward15) { player.skip(15) }
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
        .environment(\.glassMetrics, .editor)
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.s)
        .padding(.bottom, max(bottom, Spacing.s))
        .overlay(alignment: .top) { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
        // Nothing to play while recording: the microphone would hear it.
        .disabled(desk.recorder.session != nil)
        .opacity(desk.recorder.session == nil ? 1 : 0.4)
    }

    private var speed: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(RecordingPlayer.speeds, id: \.self) { Text(Self.name(of: $0)).tag($0) }
            }
        } label: {
            Text(Self.name(of: player.speed))
                .font(Macaron.title(.footnote).monospacedDigit())
                .foregroundStyle(theme.text.color)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("Speed")
        .accessibilityValue(Self.name(of: player.speed))
    }

    private static func name(of speed: Float) -> String { "\(speed.formatted(.number.precision(.fractionLength(0...2))))×" }
}
