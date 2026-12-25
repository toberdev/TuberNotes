import Foundation
import TNFormat
import TNModel

/// What the notebook tells the binding. Values only; the binding pushes
/// them to the surface after the intention that produced them returns.
package enum NotebookChange: Sendable {
    case structure([PageDescriptor], seq: StructureSeq, answering: ReportSeq?)
    /// The structure after this has the page rotated.
    case rotating(PageID, PageRotation)
    case content(PageSnapshot)
    case unloaded(PageID)
    case inkRestored(PageID, Ink, seq: InkSeq, crossing: PlyCrossing?)
    /// An undo or a redo changed what is written beside the page.
    case asideRestored(PageID, Ink)
    case compositeUpdated(PageID, Composite, layers: [Layer], beside: Beside)
    case textEditingBegan(PageID, TextEditStart)
    case textEditingEnded(PageID, LayerID)
}

/// Why the last save did not fully succeed. Typed, so the app can choose
/// the surface Part 7 names for each.
package enum SaveFailure: Sendable, Equatable {
    case insufficientSpace(needed: Int64, available: Int64)
    case io(FormatFault)
    case pagesRefused([PageID: PageRefusal])
    case indexWithheld
}

package enum CloseOutcome: Sendable, Equatable {
    case clean
    case dirty(pages: [PageID], indexUnsaved: Bool)
}
