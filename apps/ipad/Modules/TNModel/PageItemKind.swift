/// The kinds of item a page holds, as a person tells them apart to delete
/// some and keep the rest. A PDF clipping is a picture on the page, so it
/// goes with the images.
package enum PageItemKind: Sendable, CaseIterable, Hashable {
    case pen
    case highlighter
    case fill
    case text
    case image
    case link
    case note
    case tape
    case sticky
    /// A shape, and the arrows between them.
    case shape
    /// The paper of a page that lies on a board, without what is on it.
    case leaf
    case table

    package init(of stroke: InkStroke) {
        self = switch stroke.pen.kind {
        case .fountain, .ball, .brush: .pen
        case .highlighter: .highlighter
        // A task's circle goes with the writing.
        case .fill: stroke.isTaskMark ? .pen : .fill
        }
    }

    package init(of layer: Layer) {
        self = switch layer.payload {
        case .image, .pdf: .image
        case .text: .text
        case .link: .link
        case .note: .note
        case .tape: .tape
        case .sticky: .sticky
        case .shape, .arrow: .shape
        case .leaf: .leaf
        case .table: .table
        }
    }
}
