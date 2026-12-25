import Foundation
import TNModel

/// The app group's folder, where the app leaves its widgets what they show
/// (`Glance`) and they leave it what was ticked (`GlanceTick`). It is the one
/// file that reads or writes there, on either side.
///
/// The snapshot has one writer, the app. A tick has one too, the widget it was
/// tapped on, and is taken away by the app. Every file is put in place whole, so
/// a reader finds the one before or the one after.
struct GlanceStore: Sendable {
    let folder: URL

    init(folder: URL) { self.folder = folder }

    /// The app group's, or nil in a build that was signed without one, which
    /// has no widgets (`Local.xcconfig`, `TN_WIDGETS`).
    static let shared: GlanceStore? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "TNAppGroup") as? String, !group.isEmpty,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return GlanceStore(folder: folder)
    }()

    private var snapshot: URL { folder.appending(path: "glance.json") }
    private var pictures: URL { folder.appending(path: "Pictures", directoryHint: .isDirectory) }
    private var ticked: URL { folder.appending(path: "Ticks", directoryHint: .isDirectory) }

    /// Read by a widget on the Lock Screen too, so not while the iPad has not
    /// been unlocked since it was turned on, and at any time after.
    private func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: What the widgets show

    /// Nil before the app has written one, and for one of another build's
    /// shape.
    func load() -> Glance? {
        guard let data = try? Data(contentsOf: snapshot), let glance = try? JSONDecoder().decode(Glance.self, from: data),
              glance.edition == Glance.edition
        else { return nil }
        return glance
    }

    func save(_ glance: Glance) throws { try write(try JSONEncoder().encode(glance), to: snapshot) }

    func hasPicture(_ name: String) -> Bool { FileManager.default.fileExists(atPath: pictures.appending(path: name).path) }
    func keep(_ picture: Data, as name: String) throws { try write(picture, to: pictures.appending(path: name)) }
    func picture(_ name: String) -> Data? { try? Data(contentsOf: pictures.appending(path: name)) }

    func clear(_ these: Set<String>) {
        for name in these { try? FileManager.default.removeItem(at: pictures.appending(path: name)) }
    }

    /// Takes away every picture but those `kept`.
    func clearPictures(but kept: Set<String>) {
        for name in names(in: pictures) where !kept.contains(name) { try? FileManager.default.removeItem(at: pictures.appending(path: name)) }
    }

    private func names(in directory: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] }

    // MARK: What was ticked

    /// A tap as it was written down, and the files it and those before it on
    /// the same task are in.
    struct Kept: Equatable, Sendable {
        let tick: GlanceTick
        fileprivate let files: [String]
    }

    /// Each tap is a file of its own, so one made while the app takes the one
    /// before it is not taken away with that.
    func put(_ tick: GlanceTick) throws {
        try write(try JSONEncoder().encode(tick), to: ticked.appending(path: "\(UUID().uuidString).json"))
    }

    /// The last tap on each task, in the order they were made.
    func ticks() -> [Kept] {
        var kept: [GlanceTaskID: Kept] = [:]
        for name in names(in: ticked).sorted() {
            guard let data = try? Data(contentsOf: ticked.appending(path: name)), let tick = try? JSONDecoder().decode(GlanceTick.self, from: data) else { continue }
            let before = kept[tick.task]
            let last = before.map { $0.tick.made > tick.made ? $0.tick : tick } ?? tick
            kept[tick.task] = Kept(tick: last, files: (before?.files ?? []) + [name])
        }
        return kept.values.sorted { $0.tick.made < $1.tick.made }
    }

    /// `kept` was made on its page, or can't ever be.
    func drop(_ kept: Kept) {
        for name in kept.files { try? FileManager.default.removeItem(at: ticked.appending(path: name)) }
    }
}
