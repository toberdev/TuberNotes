import Foundation
import TNFormat
import TNModel
import TNNotebook

/// What an export for GoodNotes made, and what it could not.
package struct GoodNotesExport: Sendable {
    /// Something a notebook of ours has and a GoodNotes file made here does
    /// not.
    package enum Loss: Sendable, CaseIterable {
        case recordings, myNotes, notes, pageLinks, sideTabs, tags
    }

    /// How many notebooks and whiteboards are in it.
    package var made = 0
    /// Those that aren't, by name.
    package var refused: [String] = []
    package var lost: Set<Loss> = []
    /// How many were left out because they are locked.
    package var locked = 0
    package var wasStopped = false
}

extension Library {
    /// Every notebook and whiteboard in the library, in its folders, written
    /// to `sink` as GoodNotes' own backup is (`Docs/GoodNotes.md`, *A
    /// backup*). What is in the trash is not.
    ///
    /// They are written one after another, each a page at a time, so the
    /// library is never in memory. One that can't be read whole is named, and
    /// stops none of the others. An error thrown is the sink's, or the
    /// library's own list not reading: there is no file then.
    ///
    /// Locked ones are in it only for the owner, who has said so: what is in a
    /// file opens without a lock.
    package func exportGoodNotes(
        to sink: ByteSink, withLocked: Bool = false, progress: @escaping @MainActor (_ done: Int, _ of: Int) -> Void
    ) async throws -> GoodNotesExport {
        // What is on screen is in it too, so it is saved first.
        let unsaved = await flushOpen()
        return try await Self.write(store, unsaved: unsaved, withLocked: withLocked, to: sink, richText: richTextWriter, progress: progress)
    }

    @concurrent
    private nonisolated static func write(
        _ store: LibraryStore, unsaved: Set<NotebookID>, withLocked: Bool, to sink: ByteSink, richText: @escaping RichTextWriter,
        progress: @MainActor (Int, Int) -> Void
    ) async throws -> GoodNotesExport {
        let tree = try await store.listTree(under: "")
        let backup = GoodNotesBackupWriter(to: sink), count = tree.count { $0.kind == .notebook && (withLocked || !$0.isLocked) }
        var result = GoodNotesExport(), done = 0
        for item in tree {
            let path = item.parentPath.split(separator: "/").map(String.init) + [item.name]
            guard item.kind == .notebook else {
                backup.add(folder: path, look: GoodNotesBackup.FolderLook(item.decoration ?? .plain))
                continue
            }
            guard withLocked || !item.isLocked else {
                result.locked += 1
                continue
            }
            await progress(done, count)
            done += 1
            guard let id = item.notebookID, !unsaved.contains(id), let notebook = try? await store.package(at: item.relativePath),
                  let index = try? await notebook.load().index else {
                result.refused.append(item.name)
                continue
            }
            var pages = GoodNotesPageExport(index, of: notebook, to: try backup.begin(path, isWhiteboard: index.kind == .whiteboard), richText: richText)
            do {
                guard try await pages.write() else {
                    result.wasStopped = true
                    return result
                }
                try backup.end()
            } catch where error is GoodNotesPageExport.Fault || error is ZipWriter.Fault {
                try backup.abandon()
                result.refused.append(item.name)
                continue
            }
            result.made += 1
            result.lost.formUnion(pages.lost)
            if !index.sections.isEmpty { result.lost.insert(.sideTabs) }
            if index.pages.contains(where: { !index.tags[$0.id].isEmpty }) { result.lost.insert(.tags) }
            if let held = try? await store.space.recordings(of: id), !held.recordings.isEmpty { result.lost.insert(.recordings) }
            for page in index.pageIDs where !result.lost.contains(.myNotes) {
                if (try? await notebook.loadAside(of: page)) != nil { result.lost.insert(.myNotes) }
            }
        }
        try backup.finish()
        return result
    }
}

extension GoodNotesBackup.FolderLook {
    /// The nearest GoodNotes has to how a folder of ours looks, in the names
    /// it writes itself. A color it has no known name for goes by its digits,
    /// as one mixed there does.
    init(_ look: FolderDecoration) {
        let color = switch look.color {
        // Its folders are blue until someone picks a color, as ours are
        // neutral.
        case .neutral: look == .plain ? "blue" : "gray"
        case .blue: "blue"
        case .green: "green"
        case .purple: "purple"
        case .orange: "orange"
        case .red: "#D9483B"
        case .yellow: "#E5B52E"
        case .pink: "#D9569B"
        }
        self.init(color: color, symbol: Self.symbols[look.symbol.rawValue] ?? "none")
    }

    /// Theirs by the name a folder of ours keeps for its symbol.
    private static let symbols = [
        "star.fill": "star", "heart.fill": "heart", "book.closed.fill": "book", "openBook": "book", "books": "book", "briefcase.fill": "briefcase",
        "apple": "apple", "graduationcap.fill": "apple", "beaker": "beaker", "flask": "beaker", "testTube": "beaker", "calculator": "calculate",
        "globe": "world", "smile": "smile",
    ]
}
