import SwiftUI
import TNModel
import TNRecording

/// What is being recorded or listened to, floating at the foot of the
/// window over whatever is open: the recording goes on wherever the person
/// goes, and this is how they see that it is, and stop it.
struct RecordingCapsule: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recorder: Recorder { workspace.recordings.recorder }
    private var player: RecordingPlayer { workspace.recordings.player }

    var body: some View {
        Group {
            if let session = recorder.session {
                recording(session)
            } else if let item = player.item, !workspace.showsRecordings(of: item.document) {
                playing(item)
            }
        }
        .environment(\.glassMetrics, .editor)
        .transition(.arrive(from: .bottom, reduced: reduceMotion))
    }

    private func recording(_ session: Recorder.Session) -> some View {
        let isOn = session.phase == .recording
        let isPaused = session.phase == .paused || session.phase == .interrupted
        return GlassCapsule {
            place(session.document, name: isPaused ? "Recording paused" : "Recording") {
                TimelineView(.animation(minimumInterval: 1 / 15, paused: !isOn)) { _ in
                    HStack(spacing: Spacing.s) {
                        RecordingDot(isOn: isOn)
                        RecordingTime(recorder.length)
                        RecordingLevel(level: recorder.level)
                    }
                }
            }
            GlassDivider()
            GlassButton(
                name: isPaused ? "Resume recording" : "Pause recording", icon: isPaused ? .microphone : .pause,
                isEnabled: isOn || isPaused
            ) { Task { isPaused ? await recorder.resume() : await recorder.pause() } }
            GlassControl(name: "Stop recording", isEnabled: isOn || isPaused) {
                Task { await recorder.stop() }
            } label: {
                RecordingStopMark()
            }
        }
    }

    private func playing(_ item: RecordingPlayer.Item) -> some View {
        GlassCapsule {
            GlassButton(name: player.isPlaying ? "Pause" : "Play", icon: player.isPlaying ? .pause : .play) {
                player.isPlaying ? player.pause() : player.play()
            }
            place(item.document, name: RecordingWords.title(item.recording)) {
                TimelineView(.animation(minimumInterval: 1 / 5, paused: !player.isPlaying)) { _ in RecordingTime(player.time) }
            }
            GlassDivider()
            GlassButton(name: "Stop playing", icon: .close) { player.close() }
        }
    }

    /// The part that says what it is, which goes to it.
    private func place(_ document: NotebookID, name: String, @ViewBuilder label: () -> some View) -> some View {
        Button { workspace.showRecordings(of: document) } label: {
            label()
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: GlassMetrics.editor.control)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityHint("Shows the notebook's recordings")
    }
}

/// Red while it hears, and hollow while it doesn't.
struct RecordingDot: View {
    let isOn: Bool
    @Environment(\.macaron) private var theme

    var body: some View {
        Circle()
            .strokeBorder(theme.recording.color, lineWidth: isOn ? 5 : 2)
            .frame(width: 10, height: 10)
            .animation(MacaronCurve.control, value: isOn)
            .accessibilityHidden(true)
    }
}

private struct RecordingStopMark: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(theme.recording.color)
            .frame(width: 16, height: 16)
    }
}

/// A time that keeps its width as its figures change.
struct RecordingTime: View {
    let time: Int
    @Environment(\.macaron) private var theme

    init(_ time: Int) { self.time = time }

    var body: some View {
        Text(RecordingWords.time(time))
            .font(Macaron.title(.subheadline).monospacedDigit())
            .foregroundStyle(theme.text.color)
            .contentTransition(.identity)
    }
}

/// How loud it is, as four bars about a line.
private struct RecordingLevel: View {
    let level: Float
    @Environment(\.macaron) private var theme
    private static let shape: [Float] = [0.55, 1, 0.75, 0.4]

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            ForEach(Self.shape.indices, id: \.self) { bar in
                Capsule()
                    .fill(theme.muted.color)
                    .frame(width: 3, height: 3 + 15 * CGFloat(level * Self.shape[bar]))
            }
        }
        .frame(height: 18)
        // macaron: one-off a meter moves at the sound's own pace, one piece of it to the next
        .animation(.linear(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}
