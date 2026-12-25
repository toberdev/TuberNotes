import Foundation
import TNModel

/// Ink on the pasteboard, a page's own and what is on each sticky note and in
/// each cell of a table copied with it, filed as a page's is (`Ink.filed(among:)`).
struct CopiedInk {
    let own: Data
    /// By the note's identity in the copy, or the cell's. Nil when there is none, which is
    /// how a copy from before sticky notes reads.
    let held: [String: Data]?
    /// Which of the strokes are tasks, or nil when none is.
    let tasks: Data?

    init(own: Data, held: [String: Data]?, tasks: Data?) {
        self.own = own
        self.held = held
        self.tasks = tasks
    }

    init(_ ink: Ink, among layers: [Layer]) {
        let filed = ink.filed(among: layers)
        own = InkEngine.encode(filed.own)
        let written = filed.held.filter { !$0.value.isEmpty }
        held = written.isEmpty ? nil : Dictionary(uniqueKeysWithValues: written.map { ($0.key.raw.uuidString, InkEngine.encode($0.value)) })
        tasks = Self.tasks(ink.tasks(among: layers))
    }

    static func tasks(_ tasks: [PageTask]) -> Data? { tasks.isEmpty ? nil : try? JSONEncoder().encode(tasks) }

    /// None from bytes that do not read: the writing is still writing.
    static func tasks(_ data: Data?) -> [PageTask] { data.flatMap { try? JSONDecoder().decode([PageTask].self, from: $0) } ?? [] }

    func read(among layers: [Layer]) -> Result<(ink: Ink, layers: [Layer]), InkDecodeFault> {
        InkEngine.decode(own).flatMap { own in
            var held: [InkHolder: Ink] = [:]
            let holders = self.held == nil ? [:] : layers.holders
            for (holder, bytes) in self.held ?? [:] {
                guard let holder = UUID(uuidString: holder).flatMap({ holders[$0] }) else { continue }
                switch InkEngine.decode(bytes) {
                case .success(let ink): held[holder] = ink
                case .failure(let fault): return .failure(fault)
                }
            }
            return .success(Ink.gathered(own: own, held: held, layers, tasks: Self.tasks(tasks)))
        }
    }
}
