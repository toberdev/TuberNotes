import SwiftUI
import TNEditor
import TNModel
import UniformTypeIdentifiers

/// The drag payload. A retroactive `Transferable` on `PageID` would be a
/// warning, and warnings are errors; a local wrapper is not.
struct DraggedPages: Transferable, Codable, Equatable {
    /// Whose pages they are: a copy of a notebook has pages of the same names.
    let notebook: NotebookID
    /// The one in the hand, and all that go with it, itself included.
    let held: PageID
    let all: [PageID]

    static let type = UTType(exportedAs: "com.tubernotes.page")

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: type)
    }
}

typealias PageCarry = Carry<NavigatorPage>
typealias PageFrames = CarryFrames<PageID>
typealias PageDrop = CarryDrop

extension Carry where Item == NavigatorPage {
    var pages: [PageID] { ids }

    /// `others`, of the notebook in another window, after the last of `pages`
    /// to begin with.
    init(guests others: [NavigatorPage], after pages: [NavigatorPage]) {
        self.init(guests: others.map { $0.placeholder() }, at: pages.count)
    }
}

/// What of a page's cell is lifted: its card, with the ring round it if it has
/// one and without the number under it.
struct LiftedCard: Shape {
    let size: CGSize
    let hasRing: Bool

    func path(in rect: CGRect) -> Path {
        let out = hasRing ? PageCard.markGap : 0
        return Path(
            roundedRect: CGRect(origin: rect.origin, size: size).insetBy(dx: -out, dy: -out),
            cornerRadius: MacaronRadius.around(MacaronRadius.card, by: out), style: .continuous
        )
    }
}

/// Lets a page be picked up, and shows its slot while it is over the pages.
struct CarriedPage: ViewModifier {
    let notebook: NotebookID
    let page: PageID
    /// What goes with it, itself included.
    let lifted: () -> [PageID]
    let card: LiftedCard
    let frames: PageFrames
    let isCarried: Bool
    let isEnabled: Bool

    @Environment(Workspace.self) private var workspace

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .slot(CarrySlot(width: card.size.width, height: card.size.height, radius: MacaronRadius.card), isShown: isCarried)
                .contentShape([.dragPreview, .contextMenuPreview], card)
                .onDrag {
                    let dragged = DraggedPages(notebook: notebook, held: page, all: lifted()), item = NSItemProvider()
                    workspace.app.draggedPages = dragged
                    item.register(dragged)
                    return item
                }
                .lies(as: page, in: frames)
        } else {
            content
        }
    }
}
