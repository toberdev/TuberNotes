import Foundation
import TNFormat
import TNModel

/// What the links on a page say (`Docs/Contract.md`, *Links and tabs*). A
/// page's number is where it is now and a notebook's name is its own, so
/// neither is kept with the link: they are put on the layers as they are
/// drawn, and a page on the screen is drawn again when one changes.
extension Notebook {
    func named(_ layers: [Layer], on page: PageID) -> [Layer] {
        guard let record = index.heldRecord(of: page) else { return layers }
        return layers.naming(on: record.geometry) { $0.words(in: index, names: notebookNames) }
    }

    func named(_ revision: PageRevision, on page: PageID) -> PageRevision {
        revision.mapping { PlyContent(ink: $0.ink, layers: named($0.layers, on: page)) }
    }

    /// The library read what its notebooks are called.
    package func name(notebooks names: [NotebookID: String]) {
        guard !isClosed, names != notebookNames else { return }
        let was = notebookNames
        notebookNames = names
        redrawLinks { $0.words(in: index, names: was) }
    }

    /// The pages' numbers may have changed since the links were drawn.
    func renumberLinks() {
        guard let was = linkedBy else { return }
        linkedBy = nil
        guard !isClosed, was.pageIDs != index.pageIDs || was.trash.count != index.trash.count else { return }
        redrawLinks { $0.words(in: was, names: notebookNames) }
    }

    private func redrawLinks(saying was: (LinkTarget) -> String) {
        for page in index.pageIDs {
            guard case .ready(let content) = states[page] else { continue }
            let isStale = content.everyLayer.contains { layer in
                guard case .link(let link) = layer.payload else { return false }
                return was(link.target) != link.target.words(in: index, names: notebookNames)
            }
            if isStale { rerenderComposite(of: page) }
        }
    }
}
