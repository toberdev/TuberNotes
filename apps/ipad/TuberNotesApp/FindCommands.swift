import UIKit

/// Find's keys, and their rows in the Edit menu: ⌘F for the library's search
/// field or Find in an open notebook, ⌘G and ⇧⌘G for the next place and the
/// one before.
///
/// They stand in for iPadOS's own three, which are for a text view that can
/// search itself, and nothing here is one. By way of UIKit's menu: SwiftUI's
/// commands are added beside the system's, and a second one on a key is
/// refused. The rest of the menu bar is `MenuBar`'s, the one delegate an app
/// has, which puts these in it.
@MainActor
enum FindCommands {
    /// Whose finding it is: the window in front. The application answers the
    /// keys, being at the end of every responder chain, and it has no other way to
    /// the window.
    fileprivate static var workspace: Workspace? { AppDesk.ofTheApp?.front }

    static func add(to builder: any UIMenuBuilder) {
        if builder.menu(for: .find) != nil { builder.remove(menu: .find) }
        builder.insertChild(UIMenu(options: .displayInline, children: [
            UIKeyCommand(title: "Find", action: #selector(UIApplication.startFinding), input: "f", modifierFlags: .command),
            UIKeyCommand(title: "Find next", action: #selector(UIApplication.findNextPlace), input: "g", modifierFlags: .command),
            UIKeyCommand(title: "Find previous", action: #selector(UIApplication.findPreviousPlace), input: "g", modifierFlags: [.command, .shift])
        ]), atEndOfMenu: .edit)
    }
}

extension UIApplication {
    @objc fileprivate func startFinding() { FindCommands.workspace?.startFinding() }
    @objc fileprivate func findNextPlace() { FindCommands.workspace?.stepFinding { $0.next() } }
    @objc fileprivate func findPreviousPlace() { FindCommands.workspace?.stepFinding { $0.previous() } }
}
