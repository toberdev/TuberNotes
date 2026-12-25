import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNRender

/// Whiteboards in the library. An entry names a document, and is listed,
/// renamed, moved, starred, copied and trashed without asking which kind;
/// making, opening and drawing one are what differ, and are here.
extension LibraryStore {
    /// What the notebook that opens `relativePath` reads and writes through.
    package func package(at relativePath: String) async throws(LibraryError) -> any PackageStoring {
        let store = try await notebookStore(at: relativePath)
        do {
            guard try await space.document(store.notebookID) == .whiteboard else { return store }
        } catch {
            throw .format(error)
        }
        return WhiteboardPackage(space: space, whiteboardID: store.notebookID)
    }

    /// A new whiteboard of one board on `ground`, named as asked or with the
    /// first free suffix after it.
    package func createWhiteboard(named name: String, in folder: String, ground: BoardGround = .blank) async throws(LibraryError) -> LibraryItem {
        try await space.libraryCreateWhiteboard(named: name, in: folder, ground: ground)
    }

    package func boardCoverSource(of whiteboard: NotebookID) async throws(LibraryError) -> BoardCoverSource {
        try await space.libraryBoardCoverSource(of: whiteboard)
    }
}

/// What a closed whiteboard's cover is drawn from, but for the ink.
package struct BoardCoverSource: Sendable {
    package let board: BoardRecord
    package let camera: BoardCamera
    package let appearance: PageAppearance?
    /// Its last save, as `CoverSource.version` has it.
    package let saved: UInt64
    /// Its last save and its camera together.
    package let version: UInt64
}

extension SpaceStore {
    package func libraryCreateWhiteboard(named name: String, in folder: String, ground: BoardGround) throws(LibraryError) -> LibraryItem {
        try LibraryStore.validate(name: name)
        let index = WhiteboardIndex.new(id: NotebookID(), firstBoard: BoardID(), createdAt: Date(), ground: ground)
        do { try createWhiteboard(index) } catch { throw .format(error) }
        return try libraryEnter(index.id, named: name, in: folder)
    }

    package func libraryBoardCoverSource(of whiteboard: NotebookID) throws(LibraryError) -> BoardCoverSource {
        do throws(FormatFault) {
            let index = try loadWhiteboard(whiteboard)
            let view = readWhiteboardView(of: whiteboard)
            let board = index.boards.first { $0.id == view?.board } ?? index.boards[0]
            let camera = view?.cameras[board.id] ?? .home
            let saved = try lastSave(of: whiteboard)?.mark ?? 0
            return BoardCoverSource(
                board: board, camera: camera, appearance: index.appearance, saved: saved, version: Renderer.boardVersion(saved, camera)
            )
        } catch {
            throw .format(error)
        }
    }
}
