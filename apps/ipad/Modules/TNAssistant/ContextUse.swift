import Foundation

/// What fills a conversation's context, by what it is, in tokens. The
/// total is the provider's own count of the last request and its answer;
/// what each part takes is ours, from its size, and scaled so the parts
/// come to the total.
package struct ContextUse: Sendable, Equatable {
    package enum Kind: String, Sendable, CaseIterable {
        case instructions, tools, memory, pages, messages

        package var name: String {
            switch self {
            case .instructions: "Instructions"
            case .tools: "Tools"
            case .memory: "Memory"
            case .pages: "Pages"
            case .messages: "Messages"
            }
        }
    }

    package let window: Int
    package let parts: [Kind: Int]

    package var used: Int { parts.values.reduce(0, +) }
    package var free: Int { max(window - used, 0) }
    package var share: Double { min(Double(used) / Double(window), 1) }

    package init(window: Int, parts: [Kind: Int]) {
        self.window = window
        self.parts = parts
    }

    /// The parts of `request`, sized from what is in them, and brought to
    /// `counted` when the provider has said what it all came to.
    init(of request: AskRequest, counted: Int?) {
        var sizes: [Kind: Double] = [:]
        func add(_ kind: Kind, _ tokens: Double) { sizes[kind, default: 0] += tokens }
        func words(_ text: String) -> Double { Double(text.utf8.count) / 3.6 }
        let limits = request.model.provider.imageLimits
        func picture(_ image: AskImage) -> Double {
            Double(((image.width + limits.tile - 1) / limits.tile) * ((image.height + limits.tile - 1) / limits.tile))
        }
        add(.instructions, words(request.system))
        for tool in request.tools {
            let schema = (try? JSONEncoder().encode(tool.schema)).map { Double($0.count) / 3.6 } ?? 0
            add(.tools, words(tool.name) + words(tool.description) + schema)
        }
        for turn in request.turns {
            switch turn {
            case .question(let text, let images, let context):
                add(.messages, words(text))
                add(.pages, images.map(picture).reduce(0, +))
                add(.memory, context.map(words) ?? 0)
            case .answer(let text, let replay):
                // Its reasoning goes back sealed, and is some part of its
                // size; the words are what is known.
                add(.messages, max(words(text), replay.map { Double($0.data.count) / 8 } ?? 0))
            case .results(let results):
                add(.pages, results.map { words($0.text) + $0.images.map(picture).reduce(0, +) }.reduce(0, +))
            }
        }
        let sum = sizes.values.reduce(0, +)
        let scale = if let counted, sum > 0 { Double(counted) / sum } else { 1.0 }
        self.init(window: request.model.window, parts: sizes.mapValues { Int(($0 * scale).rounded()) }.filter { $0.value > 0 })
    }
}
