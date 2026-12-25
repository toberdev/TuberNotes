#if DEBUG
import Foundation
import TNLibrary
import TNModel

/// What a made-up import of a big GoodNotes library brought in differently,
/// for the pictures of the list of it, and the banner at its end
/// (`-TNSettingsPage importDifferences`).
@MainActor
enum ImportShots {
    private static let subjects = ["Biology", "Organic chemistry", "Statistics", "Art history", "Spanish", "Linear algebra"]

    static func seed(into library: Library) async throws {
        let store = library.store, name = "GoodNotes backup"
        guard try await !store.list(folder: "").contains(where: { $0.name == name }) else { return }
        let root = try await store.createFolder(named: name, in: "")
        var found = ImportFindings()
        func differs(_ item: LibraryItem, _ differences: [ImportDifference]) {
            if let id = item.notebookID { found.differing.append(.init(id: id, differences: differences)) }
        }
        for (number, subject) in subjects.enumerated() {
            let folder = try await store.createFolder(named: subject, in: root.relativePath)
            for lecture in 1...35 {
                let item = try await store.createNotebook(named: "Lecture \(lecture)", in: folder.relativePath)
                switch (lecture + number) % 12 {
                case 0: differs(item, [.init(.recordings, 1 + lecture % 3)])
                case 3: differs(item, [.init(.pictures), .init(.dashes, 2)])
                case 5: differs(item, [.init(.dashes, lecture)])
                case 8: differs(item, [.init(.pencil, 40 + lecture)])
                case 9: differs(item, [.init(.changes)])
                default: break
                }
            }
        }
        differs(try await store.createWhiteboard(named: "Pathways for the final, all on one board", in: root.relativePath, ground: .blank), [.init(.grounds), .init(.links, 3)])
        found.refused = [
            .init(name: "Old lab notebook", folder: root.relativePath, reason: "The file is damaged. Export it from GoodNotes again."),
            .init(name: "Readings", folder: "\(root.relativePath)/Art history", reason: "Something in it is bigger than 256 MB."),
        ]
        await library.importDifferences.take(found)
    }

    static func stage(in workspace: Workspace) {
        guard LaunchScene.current.settingsShot == .importDifferences else { return }
        workspace.sayDifferencesForShot("210 notebooks imported into GoodNotes backup. Couldn't import Old lab notebook and Readings. 88 notebooks came in differently.")
    }
}
#endif
