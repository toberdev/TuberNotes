import Foundation
import TNModel

/// A tool as a provider is told of it: its name, what it is for, and the
/// shape of its input. The same words for every provider. Every property is
/// required, which is what both providers' strict tools can hold to; one
/// that may be absent says how it says so.
package struct ToolDefinition: Sendable, Equatable {
    package let name: String
    package let description: String
    package let schema: JSONValue

    package init(name: String, description: String, schema: JSONValue) {
        self.name = name
        self.description = description
        self.schema = schema
    }
}

/// A tool a model asked for, as it asked. Input, so nothing in it is
/// trusted: the tool checks every field and refuses what does not hold.
/// `id` is the provider's own for the call, so what became of it can be
/// told back.
package struct ToolCall: Sendable, Equatable, Identifiable {
    package let id: String
    package let name: String
    package let input: JSONValue

    package init(id: String, name: String, input: JSONValue) {
        self.id = id
        self.name = name
        self.input = input
    }
}

/// What a tool gave, as the model is told it.
package struct ToolResult: Sendable, Equatable {
    package let id: String
    package let text: String
    package let images: [AskImage]
    package let isError: Bool

    package init(id: String, text: String, images: [AskImage] = [], isError: Bool = false) {
        self.id = id
        self.text = text
        self.images = images
        self.isError = isError
    }
}

/// A tool a provider runs on its own machines, which the app only offers
/// and shows.
package enum HostedTool: String, Sendable, Codable, CaseIterable {
    /// Searching the web, and reading a page of it.
    case web
    /// Running code, on a machine with no way out to the web.
    case code
}

extension HostedTool {
    /// The tools a provider's refusal is about: an account whose owner has
    /// turned web search off refuses the whole question that offers it.
    static func refused(in words: String) -> Set<HostedTool> {
        let words = words.lowercased().replacingOccurrences(of: "_", with: " ")
        var refused: Set<HostedTool> = []
        if words.contains("web search") || words.contains("web fetch") { refused.insert(.web) }
        if words.contains("code execution") || words.contains("code interpreter") { refused.insert(.code) }
        // A plan names the tool only by where it stood in the request.
        if words.contains("doesn't support tools") { refused = Set(allCases) }
        return refused
    }
}

/// One use of a provider's own tool.
package struct HostedStep: Sendable, Equatable {
    package enum Kind: Sendable, Equatable {
        case search, page, code
    }
    package enum State: Sendable, Equatable {
        case running, done, failed
    }

    package let id: String
    package let kind: Kind
    /// What was searched for, or the page's address, once it is known.
    package let detail: String?
    package let state: State

    package init(id: String, kind: Kind, detail: String? = nil, state: State) {
        self.id = id
        self.kind = kind
        self.detail = detail
        self.state = state
    }
}

extension JSONValue {
    /// An object schema whose every property is required and that takes no
    /// other, which is the one shape both providers' strict tools accept.
    package static func shape(_ properties: [(String, JSONValue)]) -> JSONValue {
        .object([
            "type": .string("object"),
            "properties": .object(Dictionary(uniqueKeysWithValues: properties)),
            "required": .array(properties.map { .string($0.0) }),
            "additionalProperties": .bool(false),
        ])
    }

    package static func words(_ description: String) -> JSONValue {
        .object(["type": .string("string"), "description": .string(description)])
    }

    package static func whole(_ description: String) -> JSONValue {
        .object(["type": .string("integer"), "description": .string(description)])
    }

    package static func amount(_ description: String) -> JSONValue {
        .object(["type": .string("number"), "description": .string(description)])
    }

    package static func flag(_ description: String) -> JSONValue {
        .object(["type": .string("boolean"), "description": .string(description)])
    }

    package static func oneOf(_ values: [String], _ description: String) -> JSONValue {
        .object(["type": .string("string"), "enum": .array(values.map(JSONValue.string)), "description": .string(description)])
    }

    package static func list(of items: JSONValue, _ description: String) -> JSONValue {
        .object(["type": .string("array"), "items": items, "description": .string(description)])
    }
}
