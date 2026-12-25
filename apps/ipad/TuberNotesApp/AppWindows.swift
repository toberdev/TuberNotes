import TNCore
import TNLibrary
import TNModel
import UIKit

/// Whether the app was opening again what its windows had, as `tn.windows` keeps
/// it: one that ended in the middle of it opens on Home the next time.
struct WindowsRecord: Codable, Equatable {
    var isRestoring = false
}

/// Windows as they are asked for, come and go.
extension AppDesk {
    /// Whether the iPad lets the app have more than one, which a person can turn
    /// off. Where it doesn't, nothing offers another.
    var canOpenWindows: Bool { UIApplication.shared.supportsMultipleScenes }

    /// The window the Pencil is over, or was last on, among those on the screen:
    /// the one in front, when it has been on none of their pages.
    var pencilsWindow: Workspace? {
        let there = windows.filter { $0.phase != .background }.compactMap { window in window.activeTab.map { (window, $0.editor.pencilWasHere) } }
        guard let last = there.max(by: { $0.1 < $1.1 }), last.1 > -.infinity else { return front }
        let others = there.filter { $0.1 == last.1 }.map(\.0)
        return others.first { $0 === front } ?? last.0
    }

    /// Another window beside `window`, with `notebook` in it or at Home.
    func openWindow(with notebook: NotebookID? = nil, from window: Workspace) {
        let options = UIScene.ActivationRequestOptions()
        options.requestingScene = window.scene
        activate(UISceneSessionActivationRequest(role: .windowApplication, userActivity: WindowScene.activity(with: notebook), options: options)) { [weak window] in
            window?.banner = "A new window couldn't be opened. Close one, then try again."
        }
    }

    /// `window` in front of the person, out from under Settings.
    func bring(_ window: Workspace) {
        window.isSettingsShown = false
        guard let scene = window.scene, window !== front else { return }
        activate(UISceneSessionActivationRequest(session: scene.session)) {}
    }

    private func activate(_ request: UISceneSessionActivationRequest, refused: @escaping @MainActor () -> Void) {
        UIApplication.shared.activateSceneSession(for: request) { error in
            TNLog.event(.lifecycle, "a window wasn't given: \(error)")
            Task { @MainActor in refused() }
        }
    }

    /// The window other than `window` that has the notebook at `path`, once that
    /// is known: one on its way to being opened is waited for, and so is one on its
    /// way out, by itself or with its window, which is saved first.
    func otherWindow(with path: String, than window: Workspace) async -> Workspace? {
        for _ in 0..<500 {
            if let other = opening[path], other !== window {
                try? await Task.sleep(for: .milliseconds(20))
                continue
            }
            guard let other = windows.first(where: { $0 !== window && $0.tabs.contains { $0.path == path } }), let tab = other.tabs.first(where: { $0.path == path })
            else { return nil }
            guard other.isClosing(tab.id) else { return other }
            if let leaving = other.leaving { await leaving.value } else { try? await Task.sleep(for: .milliseconds(20)) }
        }
        return nil
    }

    /// Opens in `window` what its scene had open when it was last there, unless the
    /// app ended the last time it was at this.
    func restore(_ record: WindowRecord, in window: Workspace) async {
        guard mayRestore else { return TNLog.event(.lifecycle, "the app ended as it opened its windows' notebooks again, so it opens on Home") }
        restoring += 1
        windowsStore.save(WindowsRecord(isRestoring: true))
        await window.restore(record)
        for _ in 0..<100 where window.activeTab.map({ $0.editor.partShown == nil && library.locks.isOpen($0.id) }) == true {
            try? await Task.sleep(for: .milliseconds(50))
        }
        restoring -= 1
        if restoring == 0 { windowsStore.save(WindowsRecord()) }
    }

    /// `window`'s scene has gone, closed by the person or taken back by the
    /// system. Its notebooks are saved and closed. One that couldn't be saved goes
    /// to another window, which says so. The last window is kept, at Home, for the
    /// next scene and for Siri meanwhile.
    func closed(_ window: Workspace) {
        let lease = Lease("TuberNotes window")
        window.isGone = true
        if latest === window { latest = windows.last { !$0.isGone } ?? window }
        window.leaving = Task {
            await window.leave()
            window.scene = nil
            window.leaving = nil
            if let other = windows.first(where: { !$0.isGone && $0.scene != nil }) ?? spare {
                let said = window.banner
                for tab in window.tabs { window.move(tab.id, to: other) }
                if let said, other.banner == nil { other.banner = said }
                self.remove(window)
            } else {
                keepSpare(window)
            }
            cloud.notebookClosed()
            lease.end()
        }
    }
}
