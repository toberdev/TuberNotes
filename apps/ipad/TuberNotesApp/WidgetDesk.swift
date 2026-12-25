import CoreGraphics
import Foundation
import TNCore
import TNLibrary
import TNModel
import UIKit
import WidgetKit

/// The app's side of its widgets (`Docs/Contract.md`, *Outside the app*): it
/// leaves them what they show once the app is left, takes back what may no
/// longer be shown, and makes on their pages the tasks that were ticked on one.
@MainActor
final class WidgetDesk {
    /// Nil in a build signed without an app group, which has no widgets, and in
    /// a test's own library.
    private var store: GlanceStore?
    /// Has the widgets drawn again.
    private var tell: @MainActor () -> Void
    weak var app: AppDesk?

    /// What is being drawn for them, given up when the app comes back.
    private var drawing: Task<Void, Never>?
    private var taking: Task<Void, Never>?
    private var takesAgain = false
    /// Every notebook was saved since the last of `made` was.
    private var isSaved = false
    /// The ticks made on a page that is open, whose files go once it is saved.
    /// A tick taken back on the page meanwhile is not made again.
    private var made: Set<GlanceTick> = []

    init(store: GlanceStore?, tell: @escaping @MainActor () -> Void = { WidgetCenter.shared.reloadAllTimelines() }) {
        self.store = store
        self.tell = tell
    }

    var hasWidgets: Bool { store != nil }

    #if DEBUG
    /// A test's own folder, and what it is told in the widgets' place.
    func use(_ store: GlanceStore, tell: @escaping @MainActor () -> Void) { (self.store, self.tell) = (store, tell) }
    func useNone() { store = nil }
    #endif

    // MARK: Coming and going

    /// The app is in front: what was ticked on a widget is made on its page.
    func came() {
        drawing?.cancel()
        take()
    }

    /// The app was left and every notebook is saved.
    func left() {
        guard store != nil, drawing?.isCancelled != false else { return }
        let last = drawing
        let lease = UIApplication.shared.beginBackgroundTask(withName: "TuberNotes widgets") { [weak self] in
            MainActor.assumeIsolated { self?.drawing?.cancel() }
        }
        drawing = Task {
            // One that was given up tidies up after itself before the next begins.
            await last?.value
            await take(isSaved: true)?.value
            await refresh()
            if !Task.isCancelled { drawing = nil }
            UIApplication.shared.endBackgroundTask(lease)
        }
    }

    /// Waits for what is under way.
    func settle() async {
        await taking?.value
        await drawing?.value
    }

    // MARK: What they show

    /// Draws and leaves what the widgets show now. Pictures go first, so there
    /// is none named that is not there, and what is there already is not drawn
    /// again.
    func refresh() async {
        guard let store, let app else { return }
        let locks = app.library.locks
        let glance = await GlancePainter(store: store, app: app).glance()
        // Given up, or nothing could be read: what they have is as good, and
        // what was drawn for the rest is no one's.
        guard let glance, !Task.isCancelled else { return await Self.away { store.clearPictures(but: store.load()?.pictures ?? []) } }
        let before = await Self.away { store.load() }
        guard glance != before else { return await Self.away { store.clearPictures(but: glance.pictures) } }
        do {
            try await Self.away { try store.save(glance) }
        } catch {
            return TNLog.event(.library, "the widgets' snapshot wasn't written: \(error)")
        }
        // One that was locked while this was being written.
        let shut = glance.mentioned.filter { !locks.mayShow($0) }
        if shut.isEmpty { await Self.away { store.clearPictures(but: glance.pictures) } } else { await putAway(shut) }
        tell()
    }

    /// `notebooks` may no longer be shown: nothing of them is left out there.
    func putAway(_ notebooks: Set<NotebookID>) async {
        guard let store, !notebooks.isEmpty else { return }
        // Pictures no snapshot names yet are the next one's, while one is being
        // drawn. It lets go of a notebook that locked meanwhile when it is done.
        let isDrawing = drawing != nil
        let hadAny = await Self.away { () -> Bool in
            let glance = store.load() ?? Glance()
            func clear(but kept: Set<String>) {
                if isDrawing { store.clear(glance.pictures.subtracting(kept)) } else { store.clearPictures(but: kept) }
            }
            guard !glance.mentioned.isDisjoint(with: notebooks) else {
                clear(but: glance.pictures)
                return false
            }
            let left = glance.without(notebooks)
            // Without its pictures first, should the rest not come to pass.
            clear(but: left.pictures)
            do { try store.save(left) } catch { TNLog.event(.library, "a locked notebook is still in the widgets' snapshot: \(error)") }
            return true
        }
        if hadAny { tell() }
    }

    /// Files are read and written away from the main actor, one after another.
    private static func away<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async rethrows -> Value {
        try await GlanceKeeper.shared.run(work)
    }

    // MARK: What was ticked on them

    @discardableResult
    private func take(isSaved: Bool = false) -> Task<Void, Never>? {
        guard let store else { return nil }
        takesAgain = true
        if isSaved { self.isSaved = true }
        if let taking { return taking }
        let task = Task {
            while takesAgain {
                takesAgain = false
                let isSaved = self.isSaved
                self.isSaved = false
                await take(from: store, isSaved: isSaved)
            }
            taking = nil
        }
        taking = task
        return task
    }

    private func take(from store: GlanceStore, isSaved: Bool) async {
        let kept = await Self.away { store.ticks() }
        guard !kept.isEmpty, let app, await app.whenReady() else { return }
        var done: [GlanceStore.Kept] = [], ticked: Set<GlanceTaskID> = []
        for one in kept {
            let wasMade = made.contains(one.tick)
            switch wasMade ? .made : await make(one.tick, in: app) {
            case .made:
                if one.tick.isDone { ticked.insert(one.tick.task) }
                // On an open page it is saved with the rest of the page.
                let isOpen = app.window(holding: one.tick.notebook) != nil
                if isOpen, !(isSaved && wasMade) { made.insert(one.tick) } else { done.append(one) }
            case .refused: done.append(one)
            case .notNow: break
            }
        }
        guard !done.isEmpty || !ticked.isEmpty else { return }
        // The snapshot is of before they were made, and their files are what
        // draws them ticked over it.
        let (gone, finished) = (ticked, done)
        await Self.away {
            if var glance = store.load(), glance.tasks.contains(where: { gone.contains($0.id) }) {
                let left = glance.tasks.filter { !gone.contains($0.id) }
                glance.toDo -= glance.tasks.count - left.count
                glance.tasks = left
                try? store.save(glance)
            }
            for one in finished { store.drop(one) }
        }
        made.subtract(finished.map(\.tick))
        if app.isHomeShown { app.tasks.reload() }
        tell()
    }

    private func make(_ tick: GlanceTick, in app: AppDesk) async -> TickOutcome {
        let library = app.library
        switch library.identities.resolve(tick.notebook) {
        case .live: break
        case .trashed, .collided: return .notNow
        case .missing: return say("A task you ticked on a widget is in a notebook that's no longer in your library.")
        }
        // It is ticked once its owner has taken the lock off.
        guard library.locks.mayShow(tick.notebook) else { return .notNow }
        guard let place = await app.reader.places().first(where: { $0.id == tick.notebook }),
              let tasks = await app.reader.tasks(in: place)
        else { return .notNow }
        guard let task = tasks.first(where: { $0.task.page == tick.task.page && $0.task.id == tick.task.task }), task.typedWords.map({ WordsMark($0).value }) == tick.said, !task.task.isLocked else {
            return say("A task you ticked on a widget has changed in \(place.name) since, so it isn't ticked.")
        }
        return task.task.isDone == tick.isDone ? .made : await app.tasks.make(task, tick.isDone)
    }

    private func say(_ words: String) -> TickOutcome {
        app?.say(words)
        return .refused
    }
}

/// The app group's files, one piece of work at a time.
private actor GlanceKeeper {
    static let shared = GlanceKeeper()
    func run<Value: Sendable>(_ work: @Sendable () throws -> Value) rethrows -> Value { try work() }
}

extension HomeTask {
    /// What it says where it was typed, and nil for handwriting.
    var typedWords: String? { if case .typed(let words, _, _, _) = task.words { words } else { nil } }
}

/// Puts together what the widgets show, and draws the pictures in it that are
/// not there yet.
@MainActor
struct GlancePainter {
    let store: GlanceStore
    let app: AppDesk

    /// As large as a cover and a line of writing are on the largest widget.
    private static let coverWidth = 320
    private static let letter: CGFloat = 10
    private static let tallest: CGFloat = 30
    private static let widest: CGFloat = 640
    private static let density: CGFloat = 2

    /// Nil when the library could not be gone through, or it was given up.
    func glance() async -> Glance? {
        guard let items = try? await app.library.tree() else { return nil }
        var glance = Glance()
        let recent = items.filter { $0.kind == .notebook && app.library.locks.mayShow($0) }
            .sorted { ($1.modifiedAt, $0.name) < ($0.modifiedAt, $1.name) }
        for item in recent.prefix(Glance.mostNotebooks) {
            guard let id = item.notebookID, !Task.isCancelled else { continue }
            glance.notebooks.append(Glance.Notebook(id: id, name: item.name, cover: await cover(of: item, id)))
        }
        if !app.cards.hasRead { await app.cards.reload() }
        let locks = app.library.locks
        glance.hasCards = app.cards.decks.contains { locks.mayShow($0.id) }
        if glance.hasCards { glance.due = app.cards.forecast(days: Glance.days).map { Glance.Due(day: $0.day, count: $0.count) } }
        await addTasks(to: &glance)
        return Task.isCancelled ? nil : glance
    }

    // MARK: Covers

    private func cover(of item: LibraryItem, _ id: NotebookID) async -> Glance.Picture? {
        let setting = app.pages, version = item.mark
        func name(_ isDark: Bool) -> String { "cover-\(id.raw.uuidString)-\(version)-\(setting.rawValue)-\(isDark ? "dark" : "light").png" }
        // Pages that don't follow the app look the same day and night.
        let names = setting == .matchApp ? [false, true].map { ($0, name($0)) } : [(false, name(false))]
        for (isDark, name) in names where !store.hasPicture(name) {
            guard let image = await app.library.cover(of: item, setting: setting, themeIsDark: isDark),
                  await keep(image, as: name, width: Self.coverWidth)
            else { return nil }
        }
        return Glance.Picture(light: names[0].1, dark: names.last!.1, width: Double(Self.coverWidth), height: Double(Self.coverWidth))
    }

    // MARK: Tasks

    /// What is due first, by its day, and then the rest as Home has them.
    private func addTasks(to glance: inout Glance) async {
        let toDo = await app.reader.tasks().flatMap(\.tasks).filter { !$0.task.isDone }
        glance.toDo = toDo.count
        let first = toDo.enumerated().sorted {
            ($0.element.task.due ?? .last, $0.offset) < ($1.element.task.due ?? .last, $1.offset)
        }.prefix(Glance.mostTasks).map(\.element)
        // What they have of a notebook not saved since is as it would be drawn.
        let had = Dictionary((store.load()?.tasks ?? []).compactMap { task in task.writing.map { ($0.light, $0) } }) { $1 }
        var drawn: [HomeTask.ID: Glance.Picture] = [:]
        for (_, tasks) in Dictionary(grouping: first.filter { $0.typedWords == nil }, by: { $0.task.page }) {
            guard !Task.isCancelled else { return }
            drawn.merge(await writing(of: tasks, had: had)) { $1 }
        }
        glance.tasks = first.map { task in
            Glance.Task(
                id: GlanceTaskID(page: task.task.page, task: task.task.id), notebook: task.place.id, name: task.place.name,
                words: task.typedWords, writing: drawn[task.id], due: task.task.due, isLocked: task.task.isLocked
            )
        }
    }

    /// The handwriting of tasks on one page, for light and for dark.
    private func writing(of tasks: [HomeTask], had: [String: Glance.Picture]) async -> [HomeTask.ID: Glance.Picture] {
        func name(_ task: HomeTask) -> String {
            "task-\(GlanceTaskID(page: task.task.page, task: task.task.id).key)-\(task.place.mark)"
        }
        let kept = tasks.map { task in had["\(name(task))-light.png"].flatMap { $0.names.allSatisfy(store.hasPicture) ? $0 : nil } }
        if !kept.contains(nil) { return Dictionary(uniqueKeysWithValues: zip(tasks.map(\.id), kept.compactMap(\.self))) }
        func draw(_ appearance: PageAppearance) async -> [HomeTask.ID: TaskWriting] {
            await app.reader.writing(of: tasks, letter: Self.letter, tallest: Self.tallest, widest: Self.widest, density: Self.density, appearance: appearance)
        }
        let light = await draw(.light), dark = await draw(.dark)
        var found: [HomeTask.ID: Glance.Picture] = [:]
        for task in tasks {
            guard let day = light[task.id], let night = dark[task.id] else { continue }
            let name = name(task)
            guard await keep(day.image, as: "\(name)-light.png"), await keep(night.image, as: "\(name)-dark.png") else { continue }
            found[task.id] = Glance.Picture(light: "\(name)-light.png", dark: "\(name)-dark.png", width: day.size.width, height: day.size.height)
        }
        return found
    }

    /// Writes `image` down as a PNG, no wider than `width`.
    private func keep(_ image: CGImage, as name: String, width: Int = .max) async -> Bool {
        await Task.detached(priority: .utility) { [store] in
            var picture = UIImage(cgImage: image)
            if image.width > width {
                let size = CGSize(width: width, height: image.height * width / image.width)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                picture = UIGraphicsImageRenderer(size: size, format: format).image { _ in picture.draw(in: CGRect(origin: .zero, size: size)) }
            }
            guard let data = picture.pngData() else { return false }
            do {
                try store.keep(data, as: name)
                return true
            } catch {
                TNLog.event(.library, "a widget's picture wasn't written: \(error)")
                return false
            }
        }.value
    }
}

private extension TaskDay {
    /// After every day a task can have.
    static let last = TaskDay(year: 9999, month: 12, day: 31)!
}
