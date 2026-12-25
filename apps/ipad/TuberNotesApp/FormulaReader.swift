import CoreGraphics
import FoundationModels
import TNModel
import TNRender

/// Reads a handwritten formula with the model the system has on the iPad
/// (`Docs/Contract.md`, *A formula is read by the iPad's own model*). Nothing
/// leaves the iPad, and nothing is downloaded for it.
enum FormulaReader {
    /// Whether there is one that can look at a picture: on iPadOS 27, where
    /// Apple Intelligence is on and has come down.
    private static var isAvailable: Bool {
        // Not in the SDK of an Xcode before 27.
        #if compiler(>=6.4)
        guard #available(iOS 27, *) else { return false }
        let model = SystemLanguageModel.default
        return model.isAvailable && model.capabilities.contains(.vision)
        #else
        return false
        #endif
    }

    static var current: WritingCard.Formula? { isAvailable ? { @Sendable ink in await latex(of: ink) } : nil }

    /// The LaTeX of what `ink` says; nil when it can't say.
    @concurrent static func latex(of ink: Ink) async -> String? {
        #if compiler(>=6.4)
        guard #available(iOS 27, *), let picture = await PageReader.picture(of: ink), !Task.isCancelled else { return nil }
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 800)
        let answer = try? await session.respond(options: options) {
            Attachment(picture)
            "The LaTeX of what is written in the picture:"
        }
        return answer.map { MathMarkup.source(in: $0.content) }.flatMap { $0.isEmpty ? nil : $0 }
        #else
        return nil
        #endif
    }

    /// As measured: a first reading of the strokes, handed
    /// to it as a hint, made it worse.
    private static let instructions = """
        You read handwritten mathematics. Reply with the LaTeX of what is written in the picture and nothing else: no words, no dollar signs.
        """
}
