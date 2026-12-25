/// `-TNSiri`: what Siri shows when a notebook was made and when it answered, and
/// the shortcut Start class run on the seeded library.
enum SiriShot: String {
    case made, wrote, startClass
}

#if DEBUG
import SwiftUI
import TNModel

/// The cards as wide as Siri shows them. The system draws the glass and the
/// corners of a real one.
struct SiriGallery: View {
    let shot: SiriShot

    @Environment(Workspace.self) private var workspace
    @State private var made: NotebookEntity?
    @State private var found: WrittenAbout?

    var body: some View {
        ZStack {
            // Out of the way of what a tap on one opens.
            if shot != .startClass, workspace.activeTabID == nil {
                // macaron: one-off a stand-in for somebody's wallpaper, for a screenshot.
                LinearGradient(colors: [.indigo, .purple], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                VStack(spacing: Spacing.xl) {
                    if let made { card { MadeNotebookCard(notebook: made) } }
                    if let found {
                        card {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(found.answer).font(Macaron.title(.body)).padding([.horizontal, .top], Spacing.l)
                                WrittenAboutCard(found: found)
                            }
                        }
                    }
                }
                .padding(Spacing.xl)
            }
        }
        .task { await pose() }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: Self.width)
            .background(.regularMaterial, in: .rect(cornerRadius: MacaronRadius.panel, style: .continuous))
    }

    private static let width: CGFloat = 420

    private func pose() async {
        // Once the seed is in, and has put away the notebooks it opened.
        for _ in 0..<600 where !workspace.isSeeded { try? await Task.sleep(for: .milliseconds(100)) }
        do {
            switch shot {
            case .made:
                let folder = await workspace.foldersOutside().first
                made = NotebookEntity(try await workspace.makeNotebook(named: "Lab 6", in: folder?.id))
            case .wrote:
                for place in await workspace.reader.places() { _ = await workspace.reader.readAhead(in: place) {} }
                found = try await workspace.written(about: "limit")
            case .startClass:
                let lecture = await workspace.notebooksOutside().first { $0.name == "Lecture" }
                _ = try await workspace.bring(lecture?.id)
                _ = try await workspace.addPage(.last, on: .lined, to: nil)
                _ = try await workspace.stampDate(nil, in: nil)
                _ = try await workspace.startRecording(in: nil)
            }
        } catch {
            workspace.banner = error.words
        }
    }
}
#endif
