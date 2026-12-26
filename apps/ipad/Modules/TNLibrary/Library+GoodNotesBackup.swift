import Foundation
import TNFormat
import TNModel

/// How far a backup has got.
package struct GoodNotesBackupProgress: Sendable, Equatable {
    /// Notebooks done with, and how many there are.
    package var done: Int
    package var count: Int
    /// How much of the backup is done with, from 0 to 1.
    package var fraction: Double
}

/// What a backup's import made, and what it could not bring.
package struct GoodNotesBackupImport: Sendable {
    /// The folder it all went in.
    package var folder: LibraryItem
    package var made = 0
    /// Notebooks that were already in the folder, from an import that was
    /// stopped or cut short.
    package var alreadyIn = 0
    /// How many boards of the whiteboards among those were given the ground
    /// they had in GoodNotes, which an import before boards kept their grid
    /// did not do.
    package var linedUp = 0
    /// How many recordings those were given, which an import before
    /// recordings came in left out.
    package var recordings = 0
    /// The notebooks that did not come in, by name, and why.
    package var refused: [(name: String, error: LibraryError)] = []
    /// The notebooks that aren't just what GoodNotes had, of all that were
    /// looked at, and what was refused, for the list of them.
    package var findings = ImportFindings()
    package var wasStopped = false

    package init(folder: LibraryItem) { self.folder = folder }
}

/// What an import does to the library besides putting notebooks in it.
struct GoodNotesBackupHelp: Sendable {
    /// The notebooks an import has looked at before, for all that comes in
    /// now.
    let looked: Set<NotebookID>
    /// Those one looked at for less, and of which nothing is to be said.
    let unlisted: Set<NotebookID>
    /// Puts grounds behind the boards of a whiteboard, and says whether it
    /// could.
    let setGrounds: @MainActor @Sendable (_ grounds: [BoardID: BoardGround], _ whiteboard: NotebookID) async -> Bool
}

extension Library {
    /// GoodNotes' backup, every notebook of it in the folders it was in, all
    /// in one folder called `name` in `folder`.
    ///
    /// Each notebook comes in as one picked alone does, and one that is
    /// refused stops none of the others. The folder is the backup's own, so
    /// the same backup again goes on where the last import of it stopped: a
    /// notebook already there by its name is left as it is, but for a
    /// whiteboard from before boards kept their grid, which gets it, and a
    /// notebook from before recordings came in, which gets those. One no
    /// import has looked at since then is looked at, so that what came in
    /// differently is on the list of that.
    package func importGoodNotesBackup(
        _ backup: GoodNotesBackup, named name: String, in folder: String,
        progress: @escaping @MainActor (GoodNotesBackupProgress) -> Void
    ) async throws(LibraryError) -> GoodNotesBackupImport {
        let looked = await importDifferences.looked()
        let help = GoodNotesBackupHelp(looked: looked.whole, unlisted: looked.unlisted) { [weak self] in await self?.setGrounds($0, of: $1) ?? false }
        let made = try await Self.make(backup, named: name, in: folder, store: store, richText: richText, help: help, progress: progress)
        await importDifferences.take(made.findings)
        return made
    }

    /// How much of the backup isn't in its folder yet, in bytes: what an
    /// import of it needs room for.
    package func bytesToImport(_ backup: GoodNotesBackup, named name: String, in folder: String) async -> Int {
        let root = LibraryPath.join(folder, name)
        let here = Set(((try? await store.listTree(under: root)) ?? []).map(\.relativePath))
        return backup.notebooks.reduce(0) { sum, notebook in
            let parent = notebook.folders.reduce(root) { LibraryPath.join($0, Self.shown($1, or: "Folder")) }
            let path = LibraryPath.join(parent, ItemKind.notebook.fileName(for: Self.shown(notebook.name, or: "Notebook")))
            return here.contains(path) ? sum : sum + notebook.byteCount
        }
    }

    @concurrent
    private nonisolated static func make(
        _ backup: GoodNotesBackup, named name: String, in folder: String, store: LibraryStore, richText: @escaping RichTextReader,
        help: GoodNotesBackupHelp, progress: @MainActor (GoodNotesBackupProgress) -> Void
    ) async throws(LibraryError) -> GoodNotesBackupImport {
        let existing = try await store.list(folder: folder).first { $0.kind == .folder && $0.name == name }
        let root: LibraryItem
        if let existing { root = existing } else { root = try await store.createFolder(named: name, in: folder) }
        let here = Dictionary(try await store.listTree(under: root.relativePath).map { ($0.relativePath, $0) }, uniquingKeysWith: { $1 })
        var result = GoodNotesBackupImport(folder: root)
        var paths: [[String]: String] = [[]: root.relativePath]
        let total = Double(max(backup.byteCount, 1))
        var before = 0.0
        for (index, notebook) in backup.notebooks.enumerated() {
            let size = Double(notebook.byteCount)
            await progress(GoodNotesBackupProgress(done: index, count: backup.notebooks.count, fraction: before / total))
            if Task.isCancelled {
                result.wasStopped = true
                break
            }
            defer { before += size }
            let title = shown(notebook.name, or: "Notebook")
            var parent = root.relativePath
            do throws(LibraryError) {
                parent = try await path(of: notebook.folders, in: &paths, here: here, looks: backup.looks, store: store)
                if let item = here[LibraryPath.join(parent, ItemKind.notebook.fileName(for: title))] {
                    result.alreadyIn += 1
                    await look(at: item, from: notebook, of: backup, store: store, richText: richText, help: help, result: &result)
                    continue
                }
                let data: Data
                do { data = try backup.read(notebook) } catch { throw .goodNotes(error) }
                let begun = before
                guard let made = try await makeGoodNotes(data, named: title, or: title, in: parent, store: store, richText: richText, progress: { page, pages in
                    progress(GoodNotesBackupProgress(
                        done: index, count: backup.notebooks.count, fraction: (begun + size * Double(page) / Double(max(pages, 1))) / total
                    ))
                }) else {
                    result.wasStopped = true
                    break
                }
                result.made += 1
                result.findings.take(made)
            } catch {
                result.refused.append((title, error))
                result.findings.refused.append(.init(name: title, folder: parent, reason: "\(error)"))
            }
        }
        return result
    }

    /// What an import made of `notebook` some time ago, set beside the file
    /// it came from: a whiteboard gets its grounds, either gets the recordings
    /// it hasn't had, and what came in differently is found. Nothing on a page
    /// is changed, so what was drawn while recording doesn't say so, and a file
    /// that does not read now says nothing about what is here.
    private nonisolated static func look(
        at item: LibraryItem, from notebook: GoodNotesBackup.Notebook, of backup: GoodNotesBackup, store: LibraryStore,
        richText: @escaping RichTextReader, help: GoodNotesBackupHelp, result: inout GoodNotesBackupImport
    ) async {
        guard let id = item.notebookID, let index = try? await store.package(at: item.relativePath).load().index else { return }
        var boards = await GoodNotesBoards(index.pages, in: store.space)
        guard !boards.isEmpty || !help.looked.contains(id), let file = try? GoodNotesFile(backup.read(notebook)),
              file.isWhiteboard == (item.document == .whiteboard) else { return }
        var pages = GoodNotesPages(file, isLookedAt: true, richText: richText), differences: [ImportDifference] = []
        let isAsLong = index.pages.count == pages.count
        for number in 0..<pages.count {
            guard !Task.isCancelled, let page = try? pages.page(at: number) else { return }
            // Its pages may have been put in another order since.
            differences.add(page.differences, on: isAsLong ? index.pages[number].id : nil)
            boards.lineUp(with: page, at: isAsLong ? number : nil)
        }
        // One that can't be written, for want of room, is for the next time.
        let recordings: (kept: Int, lost: Int)
        do { recordings = try await keepRecordings(of: file, in: id, store: store) } catch {
            result.refused.append((item.name, .format(error)))
            return
        }
        result.recordings += recordings.kept
        guard !Task.isCancelled else { return }
        differences.add([.recordings: recordings.lost], on: nil)
        var unaligned = boards.unlined
        if !boards.grounds.isEmpty {
            if await help.setGrounds(boards.grounds, id) { result.linedUp += boards.grounds.count } else { unaligned += boards.grounds.keys }
        }
        differences.add([.unaligned: unaligned.count], on: index.pageIDs.first { unaligned.contains(BoardID(page: $0)) })
        result.findings.looked.append(id)
        if !differences.isEmpty, !help.unlisted.contains(id) { result.findings.differing.append(.init(id: id, differences: differences)) }
    }

    /// The path of the folder `names` are, made with any above it that are
    /// not there yet.
    private nonisolated static func path(
        of names: [String], in paths: inout [[String]: String], here: [String: LibraryItem],
        looks: [[String]: GoodNotesBackup.FolderLook], store: LibraryStore
    ) async throws(LibraryError) -> String {
        for end in 0...names.count where paths[Array(names[..<end])] == nil {
            let key = Array(names[..<end])
            guard let last = key.last, let parent = paths[Array(key.dropLast())] else { continue }
            let title = shown(last, or: "Folder")
            let path = LibraryPath.join(parent, title)
            if here[path] != nil {
                paths[key] = path
                continue
            }
            let made = try await store.createFolder(named: title, in: parent)
            if let look = looks[key], FolderDecoration(look) != .plain { try await store.setDecoration(FolderDecoration(look), at: made.relativePath) }
            paths[key] = made.relativePath
        }
        guard let path = paths[names] else { throw .notAFolder(names.joined(separator: "/")) }
        return path
    }

    /// A name from the backup as one the library takes.
    private nonisolated static func shown(_ name: String, or fallback: String) -> String {
        let trimmed = String(name.replacing("\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "." })
        return trimmed.isEmpty ? fallback : trimmed
    }
}

extension FolderDecoration {
    /// The nearest of ours to how GoodNotes shows a folder. Its folders are
    /// blue until someone picks a color, so one that is only blue is one
    /// nobody has chosen for, as a plain one here is.
    init(_ look: GoodNotesBackup.FolderLook) {
        let symbol: FolderSymbol = switch look.symbol {
        case "star": .star
        case "heart": .heart
        case "book": .book
        case "briefcase": .briefcase
        case "apple", "beaker", "smile": FolderSymbol(rawValue: look.symbol)
        case "calculate": FolderSymbol(rawValue: "calculator")
        case "world": FolderSymbol(rawValue: "globe")
        default: .folder
        }
        let color = Self.color(look.color)
        self = color == .blue && look.symbol == "none" ? .plain : FolderDecoration(color: color, symbol: symbol)
    }

    private static func color(_ name: String) -> FolderColor {
        if let named = FolderColor(rawValue: name) { return named }
        guard name.hasPrefix("#"), name.count == 7, let digits = UInt32(name.dropFirst(), radix: 16) else { return .neutral }
        let (red, green, blue) = (Double(digits >> 16 & 0xFF), Double(digits >> 8 & 0xFF), Double(digits & 0xFF))
        let most = max(red, green, blue), spread = most - min(red, green, blue)
        // Black, white and the greys between have no hue to go by.
        guard most > 0, spread / most > 0.15 else { return .neutral }
        let hue = switch most {
        case red: ((green - blue) / spread * 60 + 360).truncatingRemainder(dividingBy: 360)
        case green: (blue - red) / spread * 60 + 120
        default: (red - green) / spread * 60 + 240
        }
        return switch hue {
        case ..<15: .red
        case ..<43: .orange
        case ..<70: .yellow
        case ..<170: .green
        case ..<255: .blue
        case ..<290: .purple
        case ..<345: .pink
        default: .red
        }
    }
}
