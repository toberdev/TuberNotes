import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender
import UniformTypeIdentifiers

/// Export: one intention over one request, and the files it made. The Share
/// panel and the export sheet draw from these and hand the files to the
/// system; nothing here writes one.
extension EditorViewModel {
    /// Which pages an export is for, as the Share panel offers them.
    package enum ExportScope: Hashable, Sendable {
        case thisPage, allPages, somePages
        /// What the lasso holds, on a board.
        case selection(CanvasSelection)
    }

    /// An export being put together: what the sheet is out for, and the name
    /// the notebook has in its tab, which the notebook does not know: empty
    /// when the canvas asked, which does not know it either.
    package struct ExportDraft: Identifiable, Equatable, Sendable {
        package let id = UUID()
        package let scope: ExportScope
        package let name: String
        /// The pages chosen before the sheet was asked for, by their numbers.
        package var numbers: Set<Int>?
    }

    /// What the pages go out as.
    package enum ExportFormat: Hashable, Sendable {
        /// One document, a page to a page.
        case pdf
        /// A PNG a page, at asset resolution.
        case image
        /// The same PNGs in one zip.
        case zip
        /// All of it as a file TuberNotes opens again, to go on with.
        case spud

        package var type: UTType {
            switch self {
            case .pdf: .pdf
            case .image: .png
            case .zip: .zip
            case .spud: EditorViewModel.spud
            }
        }

        package var fileExtension: String {
            switch self {
            case .pdf: "pdf"
            case .image: "png"
            case .zip: "zip"
            case .spud: SpudFile.fileExtension
            }
        }
    }

    /// The type `project.yml` declares for the app's own file.
    package nonisolated static let spud = UTType(exportedAs: "com.tubernotes.spud")

    /// Everything one export is asked for.
    package struct ExportRequest: Equatable, Sendable {
        package var format: ExportFormat
        /// Which pages, by their numbers from 1.
        package var pages: [Int]
        /// What the person called it, with no extension.
        package var name: String
        /// The page's own paper: its lines, or the photo or PDF page it is.
        package var includesPaper = true
        /// What was put on the page: the ink and every layer.
        package var includesAnnotations = true
        /// On a planner's pages, what this iPad shows from its calendars.
        package var includesEvents = true
        /// What a whiteboard's pages are made of.
        package var boardStyle = BoardExportStyle.vector
        /// The one page's selection, for an export of no more than that.
        package var selection: CanvasSelection?

        package init(
            format: ExportFormat, pages: [Int], name: String, includesPaper: Bool = true, includesAnnotations: Bool = true, includesEvents: Bool = true,
            boardStyle: BoardExportStyle = .vector, selection: CanvasSelection? = nil
        ) {
            self.format = format
            self.pages = pages
            self.name = name
            self.includesPaper = includesPaper
            self.includesAnnotations = includesAnnotations
            self.includesEvents = includesEvents
            self.boardStyle = boardStyle
            self.selection = selection
        }

        /// The name with what no file can be called taken out: a slash or a
        /// colon is a dash, and an extension that was typed is not said twice.
        package var fileName: String {
            title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.newlines)).joined(separator: "-")
        }

        /// The name with no extension, as a notebook that comes in from a
        /// `.spud` is called.
        package var title: String {
            let ending = ".\(format.fileExtension)"
            return (name.lowercased().hasSuffix(ending) ? String(name.dropLast(ending.count)) : name).trimmingCharacters(in: .whitespaces)
        }

        /// Whether there is anything to make: pages, something on them, and
        /// something to call it.
        package var isComplete: Bool {
            !pages.isEmpty && (format == .spud || includesPaper || includesAnnotations) && !fileName.isEmpty
        }
    }

    /// How far a walk has got. `done` counts pages finished.
    package struct ExportProgress: Equatable, Sendable {
        package let done: Int
        package let total: Int

        package init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }
    }

    /// A file an export made: its bytes, what they are, and what to call it.
    package struct ExportedFile: Equatable, Sendable {
        /// With its extension.
        package let name: String
        package let type: UTType
        package let data: Data
    }

    /// Why an export made nothing, by the number of the page it stopped at.
    package enum ExportRefusal: Equatable, Sendable {
        /// The notebook has no such page, or cannot read it.
        case unreadable(page: Int)
        /// A picture or a PDF on it, or under it, did not draw.
        case undrawn(page: Int)
        /// The three a `.spud` alone has: what is on screen is not saved, a
        /// recording does not read, or it is more than one file holds.
        case unsaved, unreadableRecording, tooBig
        /// The notebook's own index.
        case unreadableNotebook
    }

    // MARK: The sheet

    /// Share asked for the export sheet.
    package func draftExport(of scope: ExportScope, named name: String) {
        exportDraft = ExportDraft(scope: scope, name: name)
    }

    /// The same, whatever was being exported before.
    package func draftExport(anew scope: ExportScope, named name: String) {
        closeExport()
        draftExport(of: scope, named: name)
    }

    /// The sheet for `pages`, which can still be changed in it.
    package func draftExport(of pages: Set<PageID>, named name: String) {
        closeExport()
        let numbers = Set(notebook.pageIDs.indices.filter { pages.contains(notebook.pageIDs[$0]) }.map { $0 + 1 })
        exportDraft = ExportDraft(scope: numbers.count == notebook.pageIDs.count ? .allPages : .somePages, name: name, numbers: numbers)
    }

    /// The sheet is away: a walk still under way stops, and what the last one
    /// made is let go.
    package func closeExport() {
        exportDraft = nil
        cancelExport()
        clearExport()
    }

    /// The numbers of the pages a scope is for, as it opens: the page on
    /// screen for some pages, for the person to add to.
    package func pages(of scope: ExportScope) -> [Int] {
        switch scope {
        case .thisPage, .somePages, .selection: [currentPageIndex + 1]
        case .allPages: Array(1...pageCount)
        }
    }

    // MARK: The walk

    /// An open text box commits first, so the export has what was typed. A
    /// page the notebook does not have, or cannot read or draw, refuses the
    /// whole export, and leaves no file. A second export cancels the one in
    /// flight.
    package func export(_ request: ExportRequest) {
        TNPrecondition.require(request.isComplete, "an export is asked for with nothing in it: \(request)")
        TNPrecondition.require(!isWhiteboard || [.pdf, .spud].contains(request.format), "a whiteboard goes out as a PDF or a file of its own")
        TNPrecondition.require(request.format != .spud || request.pages == pages(of: .allPages), "a file of its own is all of a notebook")
        TNPrecondition.require(isWhiteboard || request.selection == nil, "a selection goes out of a whiteboard")
        commitTextEditing()
        exportTask?.cancel()
        clearExport()
        if request.format == .spud { return exportWhole(request) }
        let total = request.pages.count
        exportProgress = ExportProgress(done: 0, total: total)
        let renderer = notebook.renderer, isWhiteboard = isWhiteboard
        // A page asked for that is not there refuses the export as it is
        // reached, and until then the document has no links.
        let records = request.pages.compactMap { notebook.index.pages.indices.contains($0 - 1) ? notebook.index.pages[$0 - 1] : nil }
        exportTask = Task { [weak self] in
            var files: [ExportedFile] = []
            let marks = await self?.marks(on: records, for: request) ?? .none
            switch request.format {
            case .pdf where isWhiteboard:
                let data = await renderer.boardPDF(count: total, style: request.boardStyle) { await self?.exportedBoard($0, for: request) }
                if let data { files = [ExportedFile(name: "\(request.fileName).pdf", type: .pdf, data: data)] }
            case .pdf:
                let data = await renderer.pdf(pageCount: total, records: records.count == total ? records : [], marks: marks) { await self?.exportedPage($0, for: request) }
                if let data { files = [ExportedFile(name: "\(request.fileName).pdf", type: .pdf, data: data)] }
            case .image, .zip:
                for index in 0..<total {
                    guard let page = await self?.exportedPage(index, for: request),
                          let data = await renderer.flattened(
                              geometry: page.geometry, paper: page.paper, layers: page.layers, ink: page.ink, beside: page.beside, marks: marks,
                              as: UTType.png.identifier as CFString)
                    else { files = []; break }
                    let name = total == 1 ? request.fileName : "\(request.fileName) page \(request.pages[index])"
                    files.append(ExportedFile(name: "\(name).png", type: .png, data: data))
                }
                if request.format == .zip, !files.isEmpty { files = await Self.zipped(files, named: request.fileName) }
            case .spud: break
            }
            self?.finishExport(files, of: request)
        }
    }

    /// What of the calendars goes out with these pages. Which day is today does
    /// not: it is not so for whoever reads them.
    private func marks(on records: [PageRecord], for request: ExportRequest) async -> PlannerMarks {
        let planners = Set(records.compactMap { $0.paper.drawn?.planner })
        guard request.includesPaper, request.includesEvents, !planners.isEmpty, let readCalendars else { return .none }
        return PlannerMarks(events: await readCalendars(planners).events)
    }

    /// Whether any of pages `numbers`, from 1, has a date a calendar could
    /// have something on.
    package func hasPlanners(among numbers: [Int]) -> Bool {
        numbers.contains { notebook.index.pages.indices.contains($0 - 1) && notebook.index.pages[$0 - 1].paper.drawn?.planner != nil }
    }

    /// The notebook in a file of its own. It is read from what is saved, in
    /// one turn of the store, so what is on screen is saved first. No walk:
    /// it is one step however many pages there are.
    private func exportWhole(_ request: ExportRequest) {
        exportProgress = ExportProgress(done: 0, total: 1)
        exportTask = Task { [weak self, notebook] in
            await notebook.flush()
            var files: [ExportedFile] = []
            var refusal: ExportRefusal?
            if notebook.isDirty {
                refusal = .unsaved
            } else {
                do throws(DocumentCopyFault) {
                    if let data = try await notebook.store.spud(named: request.title) {
                        files = [ExportedFile(name: "\(request.fileName).\(request.format.fileExtension)", type: request.format.type, data: data)]
                    }
                } catch {
                    refusal = switch error {
                    case .page(let number): .unreadable(page: number)
                    case .recording: .unreadableRecording
                    case .tooBig: .tooBig
                    case .format: .unreadableNotebook
                    }
                }
            }
            guard !Task.isCancelled else { return }
            self?.exportRefusal = refusal
            self?.finishExport(files, of: request)
        }
    }

    /// Page `index` of a walk, as the renderer draws it, with what the
    /// request leaves out left out.
    private func exportedPage(_ index: Int, for request: ExportRequest) async -> (geometry: PageGeometry, paper: Paper?, layers: [Layer], ink: Ink, beside: Beside)? {
        // A walk cancelled before this page is reached shows no progress
        // after the cancel cleared it.
        guard !Task.isCancelled else { return nil }
        exportProgress = ExportProgress(done: index, total: request.pages.count)
        let number = request.pages[index]
        let ids = notebook.pageIDs
        // Nothing is dropped: a page that cannot be read refuses the export
        // rather than leaving a hole in it. A read the cancel cut short is no
        // refusal, because the person asked it to stop.
        guard (1...ids.count).contains(number),
              let record = notebook.index.record(of: ids[number - 1]),
              let revision = await notebook.revision(of: record.id)
        else {
            if !Task.isCancelled { exportRefusal = .unreadable(page: number) }
            return nil
        }
        let isAnnotated = request.includesAnnotations
        return (
            record.geometry, request.includesPaper ? record.paper : nil,
            isAnnotated ? revision.layers : [], isAnnotated ? revision.ink : Ink(), isAnnotated ? revision.beside : .none
        )
    }

    /// Board `index` of a walk.
    private func exportedBoard(_ index: Int, for request: ExportRequest) async -> BoardSheet? {
        guard let page = await exportedPage(index, for: request) else { return nil }
        return sheet(page.layers, page.ink, board: request.pages[index], selection: request.selection, hasGround: request.includesPaper)
    }

    private func sheet(_ layers: [Layer], _ ink: Ink, board number: Int, selection: CanvasSelection?, hasGround: Bool) -> BoardSheet {
        let board = notebook.pageIDs[number - 1]
        var layers = layers, ink = ink
        if let selection {
            layers.removeAll { !selection.layerIDs.contains($0.id) }
            ink = ink.taken(by: selection)
        }
        return BoardSheet(ground: hasGround ? notebook.index.record(of: board)?.boardGround : nil, layers: layers, ink: ink, camera: notebook.camera(of: board))
    }

    /// The dots an inch each style comes to for these boards, the fewest of
    /// any of them: a large board's picture has fewer than were asked for.
    package func boardExportDPI(of pages: [Int], selection: CanvasSelection?) async -> [BoardExportStyle: Int] {
        var found: [BoardExportStyle: Int] = [:]
        for number in pages {
            guard notebook.pageIDs.indices.contains(number - 1),
                  let revision = await notebook.revision(of: notebook.pageIDs[number - 1]) else { continue }
            let sheet = sheet(revision.layers, revision.ink, board: number, selection: selection, hasGround: false)
            for style in BoardExportStyle.allCases {
                if let dpi = sheet.dpi(style) { found[style] = min(found[style] ?? dpi, dpi) }
            }
        }
        return found
    }

    /// Off the main actor: a checksum reads every byte of every picture. No
    /// zip is more than the format's 4 GB, and memory ends long before that:
    /// the pictures are all held to be shared.
    private nonisolated static func zipped(_ files: [ExportedFile], named name: String) async -> [ExportedFile] {
        await Task.detached {
            ZipArchive.stored(files.map { ($0.name, $0.data) })
                .map { [ExportedFile(name: "\(name).zip", type: .zip, data: $0)] } ?? []
        }.value
    }

    /// Stops the walk. A cancelled export leaves no file and no refusal:
    /// the person asked for it to stop.
    package func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        exportProgress = nil
    }

    /// The panel or the sheet is done with what the last walk came to.
    package func clearExport() {
        exportedFiles = []
        exportRefusal = nil
    }

    private func finishExport(_ files: [ExportedFile], of request: ExportRequest) {
        guard !Task.isCancelled else { return }
        exportTask = nil
        // A page that could not be read has said so; one that was read and
        // came to nothing did not draw, and the walk stopped at it.
        if files.isEmpty, exportRefusal == nil, let progress = exportProgress {
            exportRefusal = .undrawn(page: request.pages[progress.done])
        }
        exportProgress = nil
        exportedFiles = files
    }
}
