import TNCanvas
import UIKit

/// Who the keyboard is typing for, asked as a key comes down.
package enum KeyboardFocus: Sendable {
    /// Nobody: a letter is free to be a shortcut.
    case nothing
    /// A text box open on the page.
    case page
    /// A field of the app's own: a name, a search, the Ask pane's question.
    case field

    @MainActor package static var now: KeyboardFocus {
        guard let holder = UIResponder.firstResponder, holder is any UIKeyInput else { return .nothing }
        let chain = sequence(first: holder) { $0.next }
        return chain.contains { $0 is PagedCanvasController } ? .page : .field
    }
}
