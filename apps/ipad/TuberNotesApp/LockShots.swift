import Foundation
import TNEditor
import TNLibrary
import TNModel

/// What a `-TNLock` shot opens, over a library with two locked notebooks.
enum LockShot: String {
    /// Home alone; the window that asks again; the one that puts a lock on;
    /// those for deleting for good and for an export.
    case home, ask, turnOn, delete, export
    /// The cover over an open notebook; and that cover coming down over the
    /// page, and going again, over and over, for a recording of it.
    case cover, tour
}

/// `-TNOwner`: who answers in the system's place, which has nobody to ask on a
/// simulator.
enum OwnerShot: String {
    case yes, canceled, canceledOnce, failed, off, none, touch, passcode
}

#if DEBUG
/// Answers as it was told to, the last answer again once they run out.
@MainActor
final class ScriptedOwner: OwnerCheck {
    var kind: OwnerKind
    var answers: [OwnerAnswer]
    /// What it was asked, in order.
    private(set) var asked: [String] = []
    private let wait: Duration

    init(kind: OwnerKind = .face(isOff: false), answers: [OwnerAnswer] = [.owner], after wait: Duration = .zero) {
        self.kind = kind
        self.answers = answers
        self.wait = wait
    }

    convenience init(_ shot: OwnerShot) {
        let kind: OwnerKind = switch shot {
        case .off: .face(isOff: true)
        case .none: .none
        case .touch: .touch(isOff: false)
        case .passcode: .passcode
        case .yes, .canceled, .canceledOnce, .failed: .face(isOff: false)
        }
        let answers: [OwnerAnswer] = switch shot {
        case .yes: [.owner]
        case .canceledOnce: [.canceled, .owner]
        case .failed: [.failed]
        default: [.canceled]
        }
        self.init(kind: kind, answers: answers, after: .milliseconds(400))
    }

    func ask(_ reason: String, by way: OwnerWay) async -> OwnerAnswer {
        asked.append(reason)
        if wait != .zero { try? await Task.sleep(for: wait) }
        return answers.count > 1 ? answers.removeFirst() : answers.first ?? .canceled
    }
}

/// Two locked notebooks, one with made-up handwriting on its page.
@MainActor
enum LockShots {
    static let name = "Journal", other = "Taxes 2025"
    static let words = ["Nobody reads this", "", "the long way home", "and then it rained"]

    static func seed(into library: Library, page: @MainActor (_ path: String, _ work: WritingShots.Work) async throws -> Void) async throws {
        let store = library.store
        let top = try await store.list(folder: "")
        for missing in [name, other] where !top.contains(where: { $0.name == missing }) { _ = try await store.createNotebook(named: missing, in: "") }
        for item in try await store.list(folder: "") where [name, other].contains(item.name) && !item.isLocked {
            guard let id = item.notebookID else { continue }
            if item.name == name {
                try await page(item.relativePath) { notebook, first in
                    notebook.inkChanged(on: first, Ink(strokes: HandwrittenSamples.messy(words, by: .everyday, mess: .usual, seed: 17, at: CGPoint(x: 80, y: 120), gap: 24 / 9).map(\.stroke)))
                }
            }
            if item.name == name, LaunchScene.current.review != nil {
                let ink = HandwrittenSamples.messy(words, mess: .none).map(\.stroke), half = ink.count / 2
                let question = ElementDrawing(ink: Ink(strokes: Array(ink[..<half])), layers: []), answer = ElementDrawing(ink: Ink(strokes: Array(ink[half...])), layers: [])
                try await store.keep(Flashcard(question: question, answer: answer, page: nil, made: 1), in: id)
            }
            try await library.setLocked(id, true)
        }
    }

    static func stage(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.lock,
              let top = try? await workspace.library.store.list(folder: ""), let journal = top.first(where: { $0.name == name }), let id = journal.notebookID
        else { return }
        let desk = workspace.lockDesk
        // Home, and its covers, first.
        if shot != .home { try? await Task.sleep(for: .seconds(1)) }
        switch shot {
        case .home: break
        case .ask: await workspace.open(path: journal.relativePath, name: name)
        case .turnOn: if let one = top.first(where: { $0.name == "Lecture" }), let id = one.notebookID { workspace.toggleLock(of: id, named: one.name) }
        case .delete: _ = await desk.ask(.delete(1), named: name)
        case .export: _ = await desk.ask(.export(2))
        case .cover, .tour:
            desk.locks.open(id)
            guard let editor = await workspace.open(path: journal.relativePath, name: name), await editor.readyToPose() else { return }
            await desk.lockNow(id)
            guard shot == .tour else { return }
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(1.5))
                await desk.openFront()
                try? await Task.sleep(for: .seconds(1.5))
                await desk.lockNow(id)
            }
        }
    }
}
#endif
