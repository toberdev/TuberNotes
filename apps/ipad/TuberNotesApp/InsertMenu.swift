import SwiftUI
import TNEditor
import TNModel
import VisionKit

/// What Insert offers, in two groups: what is brought in from outside the
/// notebook, and what is put on the page. What is done to a page is the
/// document menu's (`DocumentMenu`), so Insert keeps Add page only while the
/// bars have no Add page of their own.
enum InsertRow: Hashable {
    case photo, camera, scan, pdf, record, stopRecording
    case elements, table, link, date
    case addPage

    var title: String {
        switch self {
        case .photo: "Photo"
        case .camera: "Take a photo"
        case .scan: "Scan document"
        case .pdf: "PDF, Word or PowerPoint"
        case .record: "Record audio"
        case .stopRecording: "Stop recording"
        case .elements: "Elements"
        case .table: "Table"
        case .link: "Link"
        case .date: "Date and time"
        case .addPage: "Add page"
        }
    }

    var icon: Icon {
        switch self {
        case .photo: .photo
        case .camera: .camera
        case .scan: .scan
        case .pdf: .pdf
        case .record: .microphone
        case .stopRecording: .stop
        case .elements: .stamp
        case .table: .table
        case .link: .link
        case .date: .calendar
        case .addPage: .addPage
        }
    }

    /// The rows for one notebook, by what it is and what the iPad has.
    static func groups(
        isWhiteboard: Bool, hasCamera: Bool, canScan: Bool, isRecording: Bool, hasAddPage: Bool
    ) -> [[InsertRow]] {
        var bringIn: [InsertRow] = [.photo]
        if hasCamera { bringIn.append(.camera) }
        // Both make pages, and a board has none.
        if canScan, !isWhiteboard { bringIn.append(.scan) }
        if !isWhiteboard { bringIn.append(.pdf) }
        // One at a time, and it may be going on in another notebook.
        bringIn.append(isRecording ? .stopRecording : .record)
        // A board takes no typed words yet.
        let place: [InsertRow] = isWhiteboard ? [.elements, .table, .link] : [.elements, .table, .link, .date]
        return isWhiteboard || hasAddPage ? [bringIn, place] : [bringIn, place, [.addPage]]
    }
}

extension InsertRow {
    /// Every row there is, in its groups: the menu bar shows them all and
    /// dims what a notebook has not. Its Add page is in Page.
    static let everything = groups(isWhiteboard: false, hasCamera: true, canScan: true, isRecording: false, hasAddPage: true)
    /// The other ways to write the date.
    static let otherDates = "Write it as"
}

extension Workspace {
    /// Insert's rows for `editor`'s notebook, as things are now.
    func insertRows(in editor: EditorViewModel) -> [[InsertRow]] {
        // Nothing goes into one open to read only; a recording begun before
        // can still be stopped.
        guard !editor.isReading else { return recordings.recorder.session == nil ? [] : [[.stopRecording]] }
        let bars = arrangement[editorChrome.layout].over(editor)
        return InsertRow.groups(
            isWhiteboard: editor.isWhiteboard,
            // The source raises when there is no camera, as on the simulator.
            hasCamera: UIImagePickerController.isSourceTypeAvailable(.camera),
            canScan: VNDocumentCameraViewController.isSupported,
            isRecording: recordings.recorder.session != nil,
            hasAddPage: bars.place(of: .addPage) != .tray
        )
    }

    /// The date on the page being read, written `stamp`'s way, which is how
    /// it is written until another is chosen.
    func writeDate(_ stamp: DateStamp, in editor: EditorViewModel) {
        app.chooseDateStamp(stamp)
        editor.insertDate(stamp)
    }
}

/// Insert's rows as the editor offers them, and what one of them does: all of
/// them but the date, which the menu writes itself, and Add page's popover.
struct InsertChoices {
    let groups: [[InsertRow]]
    let choose: (InsertRow) -> Void
}

/// Insert: the system's menu off its button, pointing at it and opening out
/// of it, rather than a dialog in the middle of the page. Its rows are the
/// same in that order wherever the bar is.
struct InsertMenu: View {
    let editor: EditorViewModel
    let choices: InsertChoices

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    /// Add page's popover, out of this button.
    @State private var isAddingPage = false

    var body: some View {
        Menu {
            ForEach(choices.groups, id: \.self) { group in
                Section { ForEach(group, id: \.self, content: row) }
            }
        } label: {
            IconView(.insert)
                .font(metrics.icon)
                .foregroundStyle(theme.text.color)
                .frame(width: metrics.control, height: metrics.control)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Insert")
        .addPagePopover(isPresented: $isAddingPage, editor: editor) { choices.choose(.addPage) }
        .tablePicker(for: editor)
        .task {
            // `-TNSheet addPagePopover`: the top row's, out of this button.
            // Classic's Add page button opens its own. Late, as the colour
            // tray's is: a popover asked for in the first pass is not shown.
            guard LaunchScene.current.sheet == .addPagePopover, workspace.editorChrome.layout != .classic else { return }
            try? await Task.sleep(for: .seconds(1))
            isAddingPage = true
        }
    }

    @ViewBuilder private func row(_ row: InsertRow) -> some View {
        switch row {
        case .date:
            DateRows(stamp: workspace.dateStamp) { workspace.writeDate($0, in: editor) }
        case .addPage:
            Button(row.title, icon: row.icon) { isAddingPage = true }
        default:
            Button(row.title, icon: row.icon) { choices.choose(row) }
        }
    }
}

/// The date: a row that writes it the way it was last written, which it
/// shows, and under it the other ways, each as it would read now. One tap for
/// what is wanted nearly always, and two to change it.
private struct DateRows: View {
    let stamp: DateStamp
    let write: (DateStamp) -> Void

    var body: some View {
        let now = Date.now
        Button { write(stamp) } label: {
            // Not a `Label`: a menu drops the second line of one's title.
            Text(InsertRow.date.title)
            Text(stamp.words(for: now))
            Image(icon: InsertRow.date.icon)
        }
        Menu(InsertRow.otherDates) {
            ForEach(DateStamp.allCases, id: \.self) { way in
                // The one ticked writes too: it is a way to write it, not a
                // setting.
                Toggle(way.words(for: now), isOn: Binding { way == stamp } set: { _ in write(way) })
            }
        }
    }
}
