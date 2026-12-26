import Foundation

/// The tools past the note and the cards, as every provider is told of
/// them. What each does is the app's (`AskToolbox`); how it is described is
/// here, beside the instructions it goes with.
package enum AskTool: String, Sendable, CaseIterable {
    case look = "look_at_page"
    case lookCloser = "look_closer"
    case read = "read_pages"
    case search = "search_notes"
    case list = "list_notebooks"
    case show = "show_page"
    case addText = "add_text"
    case addPage = "add_page"
    case remember
    case forget
    case searchChats = "search_chats"
    case searchWeb = "search_web"
    case readWebPage = "read_web_page"
    case runScript = "run_script"

    /// The provider's own tool it stands in for, offered only when that one
    /// can't be had.
    package var standsInFor: HostedTool? {
        switch self {
        case .searchWeb, .readWebPage: .web
        case .runScript: .code
        default: nil
        }
    }

    package var definition: ToolDefinition {
        let notebook = ("notebook", JSONValue.words("The notebook's or whiteboard's name, or empty for the one that is open."))
        return switch self {
        case .look:
            ToolDefinition(
                name: rawValue,
                description: "See a page, or all that is on a whiteboard's board, as a picture: its handwriting, drawings and layout. Use it when how something is written or drawn matters, or before placing a note on a page you have not seen.",
                schema: .shape([notebook, ("page", .whole("The page's or board's number, from 1."))])
            )
        case .lookCloser:
            ToolDefinition(
                name: rawValue,
                description: "See part of a picture you were given drawn larger, from the page or board as it is now. Use it when something is too small to read, as writing on a big whiteboard often is.",
                schema: .shape([
                    ("image", .whole("The picture's number.")),
                    ("box", .object([
                        "type": .string("array"),
                        "items": .object(["type": .string("number")]),
                        "description": .string("[x0, y0, x1, y1]: the part to see, in pixels of that picture, from its top left corner."),
                    ])),
                ])
            )
        case .read:
            ToolDefinition(
                name: rawValue,
                description: "Read the words on up to 10 pages or boards: typed text, textbook text, and handwriting as recognized, which can be wrong. Cheaper than looking.",
                schema: .shape([notebook, ("from", .whole("The first page's number.")), ("to", .whole("The last page's number."))])
            )
        case .search:
            ToolDefinition(
                name: rawValue,
                description: "Find where their notes and textbooks say something. Give two to five telling words, as they would be written on the page. Gives passages, each with its source number.",
                schema: .shape([("query", .words("The words to find.")), ("notebook", .words("One notebook's name to look only there, or empty for everywhere you may look."))])
            )
        case .list:
            ToolDefinition(name: rawValue, description: "List the notebooks and whiteboards you may look in, with their folders and how many pages or boards each has.", schema: .shape([]))
        case .show:
            ToolDefinition(
                name: rawValue,
                description: "Take the person to a page. Only when they ask to go there or to be shown it: a source number in your answer already lets them open one.",
                schema: .shape([("source", .whole("The page's source number."))])
            )
        case .addText:
            ToolDefinition(
                name: rawValue,
                description: "Write typed text on a page or board of the open notebook, under what is there. For something they asked to have written in; a remark about their work is a note instead.",
                schema: .shape([("page", .whole("The page's or board's number.")), ("text", .words("What to write, in plain text with line breaks."))])
            )
        case .addPage:
            ToolDefinition(
                name: rawValue,
                description: "Add a page to the open notebook, not to a whiteboard, with typed text on it, such as a summary they asked for.",
                schema: .shape([("after", .whole("The number of the page it goes after.")), ("text", .words("What to write on it, in plain text with line breaks. About 350 words fit."))])
            )
        case .remember:
            ToolDefinition(
                name: rawValue,
                description: """
                    Remember one thing about the person for later chats: when they ask you to, or when they tell you something about \
                    themselves that will matter then, such as a course, an exam date or how they like to be helped. Not facts from their \
                    notes, and never health, religion, politics, identity, money, passwords or someone else's private matters.
                    """,
                schema: .shape([
                    ("text", .words("One short sentence about them.")),
                    ("topic", .oneOf(Memory.Topic.allCases.map(\.rawValue), "What it is about.")),
                    ("until", .words("The last day it is true, as 2026-05-14, or empty.")),
                ])
            )
        case .forget:
            ToolDefinition(
                name: rawValue,
                description: "Forget something remembered about the person, when they ask you to.",
                schema: .shape([("text", .words("The remembered sentence, as it was given to you."))])
            )
        case .searchChats:
            ToolDefinition(
                name: rawValue,
                description: "Look through earlier chats with this person, when they refer to one or it would help to know what was said.",
                schema: .shape([("query", .words("Two to five telling words."))])
            )
        case .searchWeb:
            ToolDefinition(
                name: rawValue,
                description: "Search the web, or published papers. Gives pages with passages, each with its number; end a sentence that rests on one with that number in square brackets.",
                schema: .shape([
                    ("query", .words("What to find, as a short plain question or phrase, with nothing private in it.")),
                    ("papers", .flag("True to look only through published papers.")),
                ])
            )
        case .readWebPage:
            ToolDefinition(
                name: rawValue,
                description: "Read a web page you found, or one the person or their notes link to.",
                schema: .shape([("url", .words("The page's address, exactly as it was given."))])
            )
        case .runScript:
            ToolDefinition(
                name: rawValue,
                description: """
                    Run a small JavaScript program for a calculation, statistics, a simulation or a check. Plain modern JavaScript with \
                    Math, BigInt and async functions; no libraries, no web, no files, and 10 seconds. console.log what you want to see, \
                    or return it.
                    """,
                schema: .shape([("code", .words("The program."))])
            )
        }
    }
}
