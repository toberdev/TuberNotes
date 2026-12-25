/// What a `-TNWindows` launch opens, over the seeded library.
enum WindowsShot: String {
    /// Lecture in a window of its own, beside the one that has Homework.
    case two
    /// Home in one, beside the one that has both.
    case home
    /// Nothing: the app keeps what its windows have, and opens it again when it is
    /// launched like this once more.
    case kept
}

#if DEBUG
import TNModel
import UIKit

@MainActor
enum WindowShots {
    static func stage(in workspace: Workspace) async {
        // `-TNOneWindow`: without the ones a launch before this one left.
        if LaunchHooks.arguments.contains("-TNOneWindow") {
            for _ in 0..<100 where workspace.scene == nil { try? await Task.sleep(for: .milliseconds(50)) }
            for session in UIApplication.shared.openSessions where session != workspace.scene?.session {
                UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
            }
        }
        guard let shot = LaunchScene.current.windows, shot != .kept else { return }
        // The first window's scene is there by the time a person could ask.
        for _ in 0..<100 where workspace.scene == nil || workspace.phase != .active { try? await Task.sleep(for: .milliseconds(50)) }
        switch shot {
        case .two: if let lecture = workspace.tabs.first(where: { $0.name == "Lecture" }) { workspace.openInNewWindow(lecture.id) }
        case .home: workspace.app.openWindow(from: workspace)
        case .kept: break
        }
    }
}
#endif
