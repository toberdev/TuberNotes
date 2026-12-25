import Foundation
import TNModel

/// What a renderer reads: asset bytes.
package protocol AssetReading: Sendable {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data
}

/// What the notebook and its renderer ask of a store. A seam because the
/// ink and durability proofs need a store that can be held open or refuse
/// on cue. `NotebookStore`, one notebook in the library's space, and
/// `WhiteboardPackage`, one whiteboard, are the production conformers.
package protocol PackageStoring: AssetReading {
    func load() async throws(FormatFault) -> LoadedNotebook
    func loadPage(_ page: PageID) async throws(FormatFault) -> PageBytes
    /// What is written beside `page` for whoever presents it, as the engine
    /// encodes a page, or nil for a page with none. No part of the page: what
    /// reads or draws one is never given it.
    func loadAside(of page: PageID) async throws(FormatFault) -> Data?
    func save(_ batch: SaveBatch) async throws(FormatFault) -> SaveReport
    func writeAsset(_ data: Data, _ ref: AssetRef) async throws(FormatFault)
    func readView() async -> ViewState?
    func writeView(_ view: ViewState) async throws(FormatFault)
    /// Whether it is open to read only on this device.
    func readReading() async -> Bool
    func writeReading(_ isReading: Bool) async throws(FormatFault)
    /// All of it as last saved, as the file `SpudFile` makes, or nil when the
    /// task was cancelled first.
    func spud(named name: String) async throws(DocumentCopyFault) -> Data?
}

/// One of a page's plies in a save.
package struct PlyWrite: Sendable, Equatable {
    package let ply: Ply
    /// What is on it, bottom to top. None for the page's own, whose are the
    /// page file's.
    package let layers: [LayerID]
    /// With the page's ink, its own, but for the page's own ply.
    package let ink: Data?

    package init(ply: Ply, layers: [LayerID] = [], ink: Data? = nil) {
        self.ply = ply
        self.layers = layers
        self.ink = ink
    }
}

/// One page's contribution to a save.
package struct PageWrite: Sendable, Equatable {
    /// The page file as it should read after this save. Complete, not a diff.
    package let file: PageFile
    package let ink: InkWrite
    /// Layers whose files must be written this save. A layer named by
    /// `file.layers` and absent here is asserted to be already on disk.
    package let layerFiles: [Layer]
    /// With `ink`, what is written on each of its sticky notes and in its
    /// tables' cells, as the engine encodes it: a stroke's transform is its
    /// place there (`Ink.filed(among:)`). Every note the page has, or a stroke
    /// that went from one to the page would be on both; of a cell, those with
    /// something in them.
    package let held: [InkHolder: Data]
    /// With `held`, the page's tables: a cell of one that `held` doesn't name
    /// has nothing written in it now.
    package let tables: [LayerID]
    /// All it has, from the lowest; none for a page nobody gave any. Complete,
    /// as the page file is: one the space has and this does not name is
    /// deleted, with all that is on it.
    package let plies: [PlyWrite]
    /// With `ink`, every task on the page, on its notes, in its cells and on
    /// its plies. Nil and those held stay as they are.
    package let tasks: [PageTask]?

    package init(
        file: PageFile, ink: InkWrite, layerFiles: [Layer], held: [InkHolder: Data] = [:], tables: [LayerID] = [], plies: [PlyWrite] = [], tasks: [PageTask]? = nil
    ) {
        self.file = file
        self.ink = ink
        self.layerFiles = layerFiles
        self.held = held
        self.tables = tables
        self.plies = plies
        self.tasks = tasks
    }

    package var pageID: PageID { file.pageID }

    /// Every layer on it, whichever ply it is on.
    var allLayers: [LayerID] { file.layers + plies.flatMap(\.layers) }

    /// A page written for the first time with nothing on it.
    package static func newBlank(_ page: PageID) -> PageWrite {
        PageWrite(file: .empty(pageID: page), ink: .unchanged, layerFiles: [])
    }
}

package enum InkWrite: Sendable, Equatable {
    case unchanged
    case archive(Data)
    /// A board's, which its store files by tile and encodes the tiles that
    /// changed of. Never a page's.
    case strokes(Ink)
}

package struct SaveBatch: Sendable, Equatable {
    /// The intended index. Always given; written only if `indexChanged`.
    package let index: NotebookIndex
    package let indexChanged: Bool
    package let pages: [PageWrite]
    /// What is written beside the pages whose asides changed, each whole.
    package let asides: [PageID: Data]

    package init(index: NotebookIndex, indexChanged: Bool, pages: [PageWrite], asides: [PageID: Data] = [:]) {
        self.index = index
        self.indexChanged = indexChanged
        self.pages = pages
        self.asides = asides
    }
}

/// Why one page's write was refused. `staging` is transient (retry);
/// everything else is the write's own fault and retrying repeats it.
package enum PageRefusal: Error, Sendable, Equatable {
    case invalidPageFile(PageFault)
    case layerFileMissing(LayerID)
    case layerNotInPage(LayerID)
    case invalidLayer(LayerFault)
    case danglingAsset(LayerID, AssetRef)
    case inkWithoutHasInk
    case hasInkWithoutContainer
    case encodeFailed(String)
    case staging(FileSystemError)

    package var isTransient: Bool {
        if case .staging = self { return true }
        return false
    }
}

package struct SaveReport: Sendable, Equatable {
    /// Pages whose files are present after this save (written or unchanged).
    package let committed: Set<PageID>
    package let refusals: [PageID: PageRefusal]
    package let indexWritten: Bool
    /// The intended pages the written index left out because their files
    /// are not present. Empty when no index was written.
    package let omitted: Set<PageID>
    /// The intended index intersected with present pages was empty, so the
    /// index was withheld. Every page in the batch stays dirty.
    package let indexWithheld: Bool
}

package struct LoadedNotebook: Sendable, Equatable {
    package let index: NotebookIndex
    package let pageFaults: [PageID: [PageFault]]
}

/// One of a page's plies as it reads.
package struct PlyBytes: Sendable, Equatable {
    package let ply: Ply
    /// None for the page's own, whose are the page's.
    package let layers: [Layer]
    package let ink: Data?
}

/// One page's bytes and what was learned reading them. A page with any
/// fault is a placeholder; `layers` holds only the layers that read.
package struct PageBytes: Sendable, Equatable {
    package let file: PageFile
    package let inkArchive: Data?
    package let layers: [Layer]
    package let faults: [PageFault]
    /// A board's ink, decoded where its tiles were read. `inkArchive` is a
    /// page's.
    package let ink: Ink?
    /// What is written on its sticky notes and in its tables' cells, for those
    /// with any, as `PageWrite` is given it.
    package let held: [InkHolder: Data]
    /// From the lowest; none for a page nobody gave any.
    package let plies: [PlyBytes]
    /// Which of the strokes on it, whichever ply they are on, are tasks
    /// (`Ink.marked(_:)`).
    package let tasks: [PageTask]

    package init(
        file: PageFile, inkArchive: Data?, layers: [Layer], faults: [PageFault], ink: Ink? = nil, held: [InkHolder: Data] = [:], plies: [PlyBytes] = [],
        tasks: [PageTask] = []
    ) {
        self.file = file
        self.inkArchive = inkArchive
        self.layers = layers
        self.faults = faults
        self.ink = ink
        self.held = held
        self.plies = plies
        self.tasks = tasks
    }
}

