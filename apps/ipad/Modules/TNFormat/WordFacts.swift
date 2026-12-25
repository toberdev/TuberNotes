import Foundation

/// What a document says that the page the system makes of it doesn't, for that
/// page to be put right by (`WordPage`, in the app). Lengths are in points. A
/// mark in the page's words says which of these is meant where
/// (`WordMarkup`).
package struct WordFacts: Encodable, Sendable, Equatable {
    /// Paper, and what is the same on each sheet of it.
    package struct Section: Encodable, Sendable, Equatable {
        package var width = 612.0, height = 792.0
        package var top = 72.0, right = 72.0, bottom = 72.0, left = 72.0
        /// From the paper's edge to its header and its footer.
        package var header = 36.0, footer = 36.0
        /// The columns, each its width and the room after it. One is empty.
        var columns: [[Double]] = []
        /// It goes on where the last one ended, on the same page.
        var isContinuous = false
        /// It begins on an odd page, 1, or on an even one, 2.
        var side = 0
        /// The number its first page has, when it doesn't go on from the last.
        var start: Int?
        /// How its pages are numbered, in Word's words.
        var numbers = "decimal"
        /// Its first page has a header and a footer of its own.
        var hasFirst = false
        /// Which part is the header and the footer, by which pages have it:
        /// `default`, `first`, `even`.
        var heads: [String: Int] = [:]
        var feet: [String: Int] = [:]

        package init() {}
    }

    struct Tab: Encodable, Sendable, Equatable {
        let at: Double
        /// `left`, `center`, `right`, `decimal`.
        let kind: String
        /// What fills it: `dot`, `hyphen`, `underscore`.
        let leader: String?
    }

    struct Edge: Encodable, Sendable, Equatable {
        let width: Double
        let color: String
        let style: String
        /// From what is in it.
        let gap: Double
    }

    struct Paragraph: Encodable, Sendable, Equatable {
        /// Which style it has, so two of one style know it.
        var style = 0
        /// No space between it and another of its style.
        var isClose: Bool?
        var isRightToLeft: Bool?
        var startsPage: Bool?
        /// It stays on the page of what is after it.
        var staysWithNext: Bool?
        var staysWhole: Bool?
        /// One line of it may stand alone at a page's edge.
        var isLoose: Bool?
        /// Its space before and after is a web page's, which two share.
        var isAutoBefore: Bool?
        var isAutoAfter: Bool?
        var tabs: [Tab]?
        var shade: String?
        var edges: [String: Edge]?
        /// The section it is the last of.
        var ends: Int?
    }

    struct Table: Encodable, Sendable, Equatable {
        /// How wide each column is.
        var columns: [Double] = []
        var align: String?
        /// Its first column is at its right.
        var isRightToLeft: Bool?
        /// From the margin to its left edge.
        var indent = 0.0
        /// Between a cell's edges and what is in it: top, right, bottom, left.
        var padding = [0.0, 5.4, 0.0, 5.4]
        /// How many rows are its head, which is on every page it goes over.
        var heads = 0
        /// Rows that stay on one page.
        var whole: [Int] = []
        /// Rows that are so high whatever is in them: the row, and how high.
        var fixed: [[Double]] = []
        /// Cells that go down over the rows after: the row, the cell, and how
        /// many rows.
        var spans: [[Int]] = []
        /// Cells with a padding of their own: the row, the cell, and it.
        var paddings: [[Double]] = []
    }

    /// Something that lies free of the text, or in it but not as the system
    /// puts it.
    struct Object: Encodable, Sendable, Equatable {
        var width = 0.0, height = 0.0
        /// In the line, as a letter is.
        var isInline = false
        /// From where: `page`, `margin`, `column`, `paragraph` and more.
        var across = "column", down = "paragraph"
        var x = 0.0, y = 0.0
        /// `left`, `center`, `right`, `top`, `bottom`, in place of a distance.
        var alignX: String?, alignY: String?
        /// The text goes `around` it, or `past` it above and below. Nil when
        /// it lies over or under the text.
        var wrap: String?
        /// Kept clear round it: top, right, bottom, left.
        var gap = [0.0, 0.0, 0.0, 0.0]
        var isBehind = false
        var order = 0.0
        /// Around the words in it: top, right, bottom, left.
        var inset: [Double]?
        /// How words stand in it: `center` or `bottom`.
        var stand: String?
        /// The share of a picture cut from each side: top, right, bottom, left.
        var crop: [Double]?
        /// In degrees, and flipped left to right, 1, or top to bottom, 2.
        var turn = 0.0
        var flip = 0
        /// Several things that move as one.
        var isGroup = false
    }

    package var sections: [Section] = []
    var paragraphs: [Paragraph] = []
    var tables: [Table] = []
    var objects: [Object] = []
    /// Its even pages have a header and a footer of their own.
    var hasEvenPages = false
    /// How far apart the tab stops are that nobody set.
    var tab = 36.0
    /// The part each footnote is.
    var notes: [Int] = []
    /// How many pages Word made of it when it saved it.
    package var pageCount: Int?
    /// A table's edge is at the margin, as in Word since 2013, and not its
    /// words.
    var isTableAtMargin = true

    package init() {}
}
