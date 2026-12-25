import SwiftUI
import TNEditor
import TNModel
import TNNotebook

/// What a tap did, in a pill of glass beside it, gone again on its own: what
/// two fingers took back, or that paint bucket found no closed area. It is
/// over the page and takes no touch.
struct TapLabel: View {
    let note: EditorViewModel.TapNote?
    /// What the chrome covers of the canvas, which the label keeps out of.
    let clear: UIEdgeInsets
    let size: CGSize

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The note on the page. It outlives `note`'s turn by none: a new one
    /// takes its place where the fingers are now.
    @State private var shown: EditorViewModel.TapNote?
    @State private var labelSize = CGSize.zero

    /// Long enough to read four words.
    private static let stays: Duration = .seconds(1.3)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let shown {
                label(shown)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { labelSize = $0 }
                    .offset(offset(of: shown))
                    .transition(.appear(reduced: reduceMotion))
                    .id(shown.serial)
            }
        }
        .allowsHitTesting(false)
        .task(id: note?.serial) {
            guard let note else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { shown = note }
            AccessibilityNotification.Announcement(note.words).post()
            try? await Task.sleep(for: Self.stays)
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduceMotion)) { shown = nil }
        }
    }

    private func offset(of note: EditorViewModel.TapNote) -> CGSize {
        switch note.says {
        case .undid, .nothingToUndo: Self.place(labelSize, beside: note.place, in: size, clear: clear)
        case .nothingToFill, .savedElement, .madeCard: Self.place(labelSize, over: note.place, in: size, clear: clear)
        // Off the ruler's upper edge, by as much as a line may begin from it.
        case .linesFollowRuler: Self.place(labelSize, over: note.place.insetBy(dx: 0, dy: -Self.ruler), in: size, clear: clear)
        }
    }

    /// Half the ruler, and air enough that a line along it is not under the
    /// label.
    private static let ruler: CGFloat = 44 + Spacing.xl

    private func label(_ note: EditorViewModel.TapNote) -> some View {
        GlassCapsule {
            HStack(spacing: Spacing.s) {
                if case .undid = note.says { IconView(.undo).font(MacaronGlass.count) }
                if case .linesFollowRuler = note.says { IconView(.lineUp).font(MacaronGlass.count) }
                if case .savedElement = note.says { IconView(.stamp).font(MacaronGlass.count) }
                if case .madeCard = note.says { IconView(.cards).font(MacaronGlass.count) }
                Text(note.words).font(MacaronGlass.count)
            }
            .foregroundStyle(theme.text.color)
            .padding(.horizontal, Spacing.s)
        }
        .environment(\.glassMetrics, .editor)
        .fixedSize()
        .accessibilityHidden(true)
    }

    /// The label's corner: past the finger on the right, half way down the two
    /// of them, or before the one on the left when there is no room there;
    /// always in what the chrome leaves clear.
    static func place(_ label: CGSize, beside fingers: CGRect, in size: CGSize, clear: UIEdgeInsets) -> CGSize {
        // A fingertip and a little air.
        let gap: CGFloat = 32
        let margin = Spacing.s
        let least = CGPoint(x: clear.left + margin, y: clear.top + margin)
        let most = CGPoint(x: size.width - clear.right - margin - label.width, y: size.height - clear.bottom - margin - label.height)
        let after = fingers.maxX + gap, before = fingers.minX - gap - label.width
        let x = after <= most.x ? after : before
        return CGSize(
            width: max(least.x, min(x, most.x)),
            height: max(least.y, min(fingers.midY - label.height / 2, most.y))
        )
    }

    /// Over the Pencil, whose hand is beside it and under it, or under it when
    /// there is no room over it.
    static func place(_ label: CGSize, over tap: CGRect, in size: CGSize, clear: UIEdgeInsets) -> CGSize {
        let margin = Spacing.s
        let least = CGPoint(x: clear.left + margin, y: clear.top + margin)
        let most = CGPoint(x: size.width - clear.right - margin - label.width, y: size.height - clear.bottom - margin - label.height)
        let above = tap.minY - label.height
        return CGSize(
            width: max(least.x, min(tap.midX - label.width / 2, most.x)),
            height: max(least.y, min(above >= least.y ? above : tap.maxY, most.y))
        )
    }
}

extension EditorViewModel.TapNote {
    var words: String {
        switch says {
        case .nothingToUndo: "Nothing to undo"
        case .nothingToFill: "This area isn't closed"
        case .linesFollowRuler: "Lines snap to the edge"
        case .savedElement: "Saved to Elements"
        case .madeCard: "Card made. Review is on Home"
        case .undid(let edit): Self.words(edit)
        }
    }

    private static func words(_ edit: UndoneEdit) -> String {
        switch edit {
        case .strokes(1): "Undid 1 stroke"
        case .strokes(let count): "Undid \(count) strokes"
        case .fill: "Undid a fill"
        case .task: "Undid a task"
        case .erasing: "Undid erasing"
        case .added(.image): "Undid a photo"
        case .added(.pdf): "Undid a PDF"
        case .added(.link): "Undid a link"
        case .added(.text): "Undid a text box"
        case .added(.note): "Undid a note"
        case .added(.tape): "Undid tape"
        case .added(.sticky): "Undid a sticky note"
        case .added(.shape): "Undid a shape"
        case .added(.arrow): "Undid an arrow"
        case .added(.leaf): "Undid a page"
        case .added(.table): "Undid a table"
        case .addedRow: "Undid adding a row"
        case .addedColumn: "Undid adding a column"
        case .deletedRow: "Undid deleting a row"
        case .deletedColumn: "Undid deleting a column"
        case .items(let count): "Undid \(count) items"
        case .deleting: "Undid deleting"
        case .typing: "Undid typing"
        case .move: "Undid a move"
        case .addedPly: "Undid adding a layer"
        case .deletedPly: "Undid deleting a layer"
        case .hidPly: "Undid hiding a layer"
        case .showedPly: "Undid showing a layer"
        case .movedToPly: "Undid moving to a layer"
        case .rotatedPage: "Undid rotating a page"
        case .trashedPage: "Undid moving a page to the Trash"
        case .restoredPage: "Undid restoring a page"
        case .movedPage: "Undid moving a page"
        case .trashedPages: "Undid moving pages to the Trash"
        case .movedPages: "Undid moving pages"
        case .pastedPage: "Undid pasting a page"
        case .pastedPages: "Undid pasting pages"
        case .duplicatedPage: "Undid duplicating a page"
        case .duplicatedPages: "Undid duplicating pages"
        case .addedPages(1): "Undid adding a page"
        case .addedPages(let count): "Undid adding \(count) pages"
        case .addedBoard: "Undid adding a board"
        case .duplicatedBoard: "Undid duplicating a board"
        case .deletedBoard: "Undid deleting a board"
        case .aside: "Undid a change to My notes"
        case .change: "Undid 1 change"
        }
    }
}
