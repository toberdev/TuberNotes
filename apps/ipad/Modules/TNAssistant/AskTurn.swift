import Foundation
import TNModel

/// What a question carries besides its words, as the composer's chip names
/// it. The picture is drawn only at send.
package struct AskAttachment: Sendable, Equatable, Hashable, Codable {
    /// What the chip says: "Page 7".
    package let title: String

    package init(title: String) {
        self.title = title
    }
}

/// A place in the library an answer read or points to: a page, and the part
/// of it, when the tool knew which. `number` is what the model calls it by,
/// in square brackets, and is never used twice in a conversation.
package struct AskSource: Sendable, Equatable, Hashable, Codable, Identifiable {
    package let number: Int
    package let notebook: NotebookID
    /// The notebook's name as it was when it was read.
    package let name: String
    package let page: PageID
    package let pageNumber: Int
    /// The part of the page, `[x, y, width, height]` in page points, or nil
    /// for the whole of it.
    package let box: [Double]?
    /// True for a whiteboard's, and absent for a notebook's, as in the chats
    /// kept before a whiteboard could be asked about.
    private let board: Bool?

    package var id: Int { number }
    package var isBoard: Bool { board == true }
    /// "p. 3", "board 2".
    package var shortPlace: String { "\(isBoard ? "board" : "p.") \(pageNumber)" }
    package var title: String { "\(name), \(shortPlace)" }
    package var region: PageRect? {
        guard let box, box.count == 4 else { return nil }
        return PageRect(x: box[0], y: box[1], width: box[2], height: box[3])
    }

    package init(number: Int, notebook: NotebookID, name: String, page: PageID, pageNumber: Int, region: PageRect? = nil, isBoard: Bool = false) {
        board = isBoard ? true : nil
        self.number = number
        self.notebook = notebook
        self.name = name
        self.page = page
        self.pageNumber = pageNumber
        box = region.map { [$0.x, $0.y, $0.width, $0.height] }
    }
}

/// A page on the web an answer rests on. Its number is past any a place in
/// the library has, and is never used twice in a chat.
package struct AskLink: Sendable, Equatable, Hashable, Codable {
    package let number: Int
    package let title: String
    package let url: URL

    /// The first one's number is the next after this.
    package static let base = 1_000
    /// The same, for those the app's own search found.
    package static let foundBase = 2_000

    package init(number: Int, title: String, url: URL) {
        self.number = number
        self.title = title
        self.url = url
    }

    /// The site, as a chip names it.
    package var site: String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// One thing the assistant did on its way to an answer, as the pane lists
/// it: a thought in the provider's words, or a tool, in ours.
package struct AskStep: Sendable, Equatable, Codable, Identifiable {
    package enum Kind: String, Sendable, Codable {
        case thought, look, search, read, note, card, write, organize, remember, web, code
    }

    package enum State: Sendable, Equatable, Codable {
        case running
        /// Waiting for the person to say whether it may.
        case asking(AskProposal)
        case done
        /// The person said no.
        case skipped
        case failed(String)
    }

    package let id: String
    package let kind: Kind
    /// What it says while it happens, "Searching the library", and after,
    /// "Searched the library for “integral test”".
    package internal(set) var doing: String
    package internal(set) var did: String
    package internal(set) var state: State
    package internal(set) var sources: [AskSource]

    package init(id: String, kind: Kind, doing: String, did: String, state: State = .running, sources: [AskSource] = []) {
        self.id = id
        self.kind = kind
        self.doing = doing
        self.did = did
        self.state = state
        self.sources = sources
    }

    package var words: String { state == .running ? doing : did }
}

/// A change the assistant asks to make before it makes it: what it would
/// do, and to what.
package struct AskProposal: Sendable, Equatable, Codable {
    package let title: String
    package let detail: String

    package init(title: String, detail: String = "") {
        self.title = title
        self.detail = detail
    }
}

/// A piece of an answer, in the order the model gave them.
package enum AskPart: Sendable, Equatable, Codable {
    case words(String)
    case card(AskCard)
}

/// A note an answer asked for, and what became of it.
package struct AskNote: Identifiable, Sendable, Equatable {
    package let request: NoteRequest
    package internal(set) var outcome: NoteOutcome?

    package var id: String { request.id }

    package init(request: NoteRequest, outcome: NoteOutcome?) {
        self.request = request
        self.outcome = outcome
    }
}

/// One question and its answer, as the pane draws them.
package struct AskTurn: Identifiable, Sendable, Equatable {
    package enum State: Sendable, Equatable {
        /// Sent; nothing back yet.
        case waiting
        /// The answer is arriving, or its tools are running.
        case streaming
        /// It ended, and why.
        case ended(StopReason)
        /// The person stopped it; the answer is kept as far as it got.
        case stopped
        /// It never got an answer, or lost the one it was getting.
        case failed(AskFailure)
    }

    package let id: UInt64
    package let question: String
    package let attachments: [AskAttachment]
    /// What the menu called the model that answered.
    package let modelName: String
    package let provider: ProviderID
    package internal(set) var parts: [AskPart] = []
    package internal(set) var steps: [AskStep] = []
    package internal(set) var state: State
    package internal(set) var usage: AskUsage?
    /// How long it took, once it has ended.
    package internal(set) var seconds: Double?
    /// The notes the answer asked for, in order, and what became of each.
    package internal(set) var notes: [AskNote] = []
    /// The pictures the notes' boxes are in, by number, for the pane to crop
    /// a note's ink from. In memory: a saved chat has none.
    package internal(set) var images: [AskImage] = []
    /// The pages on the web it rests on.
    package internal(set) var links: [AskLink] = []
    /// What was remembered from this turn, for the pane to say so.
    package internal(set) var remembered: [UUID] = []

    /// The answer's words alone.
    package var answer: String {
        parts.compactMap { if case .words(let words) = $0 { words } else { nil } }.joined(separator: "\n\n")
    }

    /// The answer's words as a model is given them again: a web page by its
    /// address, since its number was the app's.
    package var said: String {
        links.reduce(answer) { $0.replacingOccurrences(of: "[\($1.number)]", with: "(\($1.url.absoluteString))") }
    }

    /// The tool steps, without the thoughts between them.
    package var actions: [AskStep] { steps.filter { $0.kind != .thought } }

    /// Every place its steps read, by number.
    package var sources: [Int: AskSource] {
        Dictionary(steps.flatMap(\.sources).map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
    }

    package var isOpen: Bool {
        switch state {
        case .waiting, .streaming: true
        case .ended, .stopped, .failed: false
        }
    }

    mutating func say(_ words: String) {
        if case .words(let before) = parts.last {
            parts[parts.count - 1] = .words(before + words)
        } else {
            // A round's words may open on the line break that followed a
            // tool; a part of its own needs none.
            let opening = String(words.drop(while: \.isWhitespace))
            if !opening.isEmpty { parts.append(.words(opening)) }
        }
    }
}
