import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// The links in the PDFs on the pages in custody, read as each page's
/// content is pushed and told to the runtime.
///
/// Cache: the links of a PDF page. Owner: this. Bound: the PDF pages on the
/// notebook pages the runtime holds content for. Evictor: `drop`, as each of
/// those is unloaded or leaves the notebook.
@MainActor
final class PageLinkBook {
    private struct Sources: Equatable {
        let paper: PDFPlace?
        let clippings: Set<PDFPlace>
        var all: Set<PDFPlace> { paper.map { clippings.union([$0]) } ?? clippings }
    }

    private let pdf: PDFGuide
    private let assets: any AssetReading
    private var sources: [PageID: Sources] = [:]
    private var links: [PDFPlace: [PDFLink]] = [:]
    private var asked: Set<PDFPlace> = []
    private(set) var reading: Task<Void, Never>?
    var onRead: (@MainActor (PageLinks, PageID) -> Void)?

    init(pdf: PDFGuide, assets: any AssetReading) {
        self.pdf = pdf
        self.assets = assets
    }

    /// `page` has this paper and these layers now.
    func holds(_ page: PageID, paper: Paper?, layers: [Layer]) {
        var place: PDFPlace?
        if case .pdf(let asset, let index)? = paper { place = PDFPlace(asset: asset, page: index) }
        let clippings = layers.compactMap { layer -> PDFPlace? in
            if case .pdf(let clipping) = layer.payload { PDFPlace(asset: clipping.asset, page: clipping.sourcePageIndex) } else { nil }
        }
        let next = Sources(paper: place, clippings: Set(clippings))
        let was = sources[page]
        guard next != was else { return }
        sources[page] = next
        prune()
        // A page with no PDF was never told anything, and needs no telling.
        if was == nil, next.all.isEmpty { return }
        tell(page)
        read()
    }

    func drop(_ page: PageID) {
        guard sources.removeValue(forKey: page) != nil else { return }
        prune()
    }

    func keep(only pages: Set<PageID>) {
        for page in sources.keys where !pages.contains(page) { drop(page) }
    }

    #if DEBUG
    /// The PDF pages whose links are kept, for a test to count.
    var held: [PDFPlace] { Array(links.keys) }
    #endif

    private func prune() {
        let held = sources.values.reduce(into: Set<PDFPlace>()) { $0.formUnion($1.all) }
        links = links.filter { held.contains($0.key) }
    }

    private func tell(_ page: PageID) {
        guard let source = sources[page], source.all.allSatisfy({ links[$0] != nil }) else { return }
        onRead?(PageLinks(paper: source.paper, links: links.filter { source.all.contains($0.key) && !$0.value.isEmpty }), page)
    }

    private func read() {
        guard reading == nil else { return }
        reading = Task(priority: .utility) { [weak self, pdf, assets] in
            while let (asset, pages) = self?.wanted() {
                let found = await pdf.links(of: asset, on: pages) { try? await assets.readAsset(asset) }
                guard let self else { return }
                for (place, own) in found { links[place] = own }
                prune()
                let read = Set(found.keys)
                for (page, source) in sources where !source.all.isDisjoint(with: read) { tell(page) }
            }
            self?.reading = nil
        }
    }

    /// The PDF pages still to be read, of one PDF.
    private func wanted() -> (AssetRef, Set<Int>)? {
        let missing = sources.values.reduce(into: Set<PDFPlace>()) { $0.formUnion($1.all.filter { links[$0] == nil }) }
        guard let asset = missing.first?.asset else { return nil }
        return (asset, Set(missing.filter { $0.asset == asset }.map(\.page)))
    }
}

/// What is known about a link a finger touched, up beside it until it is
/// put away: where it goes, and what can be done about it.
package struct LinkCard: Identifiable, Equatable {
    package let id: UInt64
    package let link: TouchedLink
    /// The number of the notebook page an address inside its PDF goes to;
    /// nil for an address out of the app.
    package let page: Int?
    package var frame: CGRect { link.frame }
}

/// The address of some words, being asked for beside them.
package struct LinkAddressing: Identifiable {
    package let id: UInt64
    package let frame: CGRect
    /// What they open now.
    package let held: String?
    fileprivate let choose: @MainActor (String?) -> Void
    fileprivate let end: @MainActor () -> Void
}

/// A link to a page, wanted to go somewhere else.
package struct LinkEditing: Identifiable, Equatable {
    package let page: PageID
    package let layer: LayerID
    /// Where it goes now.
    package let target: LinkTarget
    package var id: LayerID { layer }
}

/// Why a link inside a PDF went nowhere.
package enum LostPDFPage: Sendable, Equatable {
    case inTrash, gone
}

extension EditorViewModel {
    // MARK: Following

    func linkTouched(on page: PageID, _ link: TouchedLink, _ touch: LinkTouch) {
        linkTouches += 1
        switch (touch, link.target) {
        case (.tap, .pdf(let place)), (.open, .pdf(let place)): go(to: place)
        case (.hold, .pdf(let place)):
            guard let page = position(of: place) else { return go(to: place) }
            showCard(for: link, page: page + 1)
        case (.hold, .address): showCard(for: link, page: nil)
        case (.tap, .address(let address)): tapped(address, link)
        case (.open, .address(let address)): onAddressActivated(address)
        case (.copy, .address(let address)): copy(address)
        case (.edit, .address(let address)):
            guard !isReading, case .words(let words) = link.origin else { return }
            askAddress(held: address.url.absoluteString, at: link.frame) { [weak self] next in
                self?.relink(words, on: page, to: next)
            }
        case (.copy, .pdf), (.edit, .pdf): return
        }
    }

    /// Opened, unless it may not be where it looks to go: then it is shown
    /// first. What a PDF's link looks like is the words printed under it.
    private func tapped(_ address: WebAddress, _ link: TouchedLink) {
        switch link.origin {
        case .words(let words): address.isDisguised(behind: words.words) ? showCard(for: link, page: nil) : onAddressActivated(address)
        case .pdf(let place, let area):
            guard !address.isDisguised(behind: nil), let readWords else {
                return address.isDisguised(behind: nil) ? showCard(for: link, page: nil) : onAddressActivated(address)
            }
            let assets = readableAssets, touch = linkTouches
            Task { [weak self] in
                let words = await readWords(place, area) { try? await assets.readAsset(place.asset) }
                self?.settle(touch, address, link, isDisguised: address.isDisguised(behind: words))
            }
            // Words that take longer than a person waits for a tap: what is
            // shown for one not read is the card. Opened late, it would take
            // the page from under whatever they had gone on to.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                self?.settle(touch, address, link, isDisguised: true)
            }
        }
    }

    /// The first answer to `touch`, unless another link was touched since,
    /// or the Pencil is writing.
    private func settle(_ touch: Int, _ address: WebAddress, _ link: TouchedLink, isDisguised: Bool) {
        guard touch == linkTouches else { return }
        linkTouches += 1
        guard !binding.surface.isStrokeInFlight else { return }
        isDisguised ? showCard(for: link, page: nil) : onAddressActivated(address)
    }

    private func showCard(for link: TouchedLink, page: Int?) {
        linkCard = LinkCard(id: (linkCard?.id ?? 0) + 1, link: link, page: page)
    }

    package func dismissLinkCard() { linkCard = nil }

    /// Open link, from the card.
    package func openLink(of card: LinkCard) {
        linkCard = nil
        switch card.link.target {
        case .address(let address): onAddressActivated(address)
        case .pdf(let place): go(to: place)
        }
    }

    /// Copy link, from the card.
    package func copyLink(of card: LinkCard) {
        linkCard = nil
        if case .address(let address) = card.link.target { copy(address) }
    }

    /// An email as it is written, and a web address whole, as a link that
    /// pastes as one.
    private func copy(_ address: WebAddress) {
        if address.isEmail { pasteboard.string = address.place } else { pasteboard.url = address.url }
    }

    /// Where in the notebook a page of a PDF is now: the first, when it was
    /// duplicated.
    private func position(of place: PDFPlace) -> Int? { outlinePages.firstIndex { $0.place == place } }

    private func go(to place: PDFPlace) {
        if let position = position(of: place) {
            scroll(to: outlinePages[position].id)
        } else {
            let isTrashed = trashedPages.contains { Self.place(of: $0.page.paper) == place }
            onPDFPageLost(isTrashed ? .inTrash : .gone)
        }
    }

    // MARK: The outline

    /// An entry of the outline was tapped: to its page, or, when it has
    /// none, open or closed.
    package func follow(_ row: OutlineRow) {
        guard let page = row.page else {
            if row.hasInner { guide.toggle(row.id) }
            return
        }
        guide.choose(row.id)
        scroll(to: page)
    }

    /// The PDF page a paper is.
    static func place(of paper: Paper) -> PDFPlace? {
        if case .pdf(let asset, let index) = paper { PDFPlace(asset: asset, page: index) } else { nil }
    }

    // MARK: Making

    func linkAddressRequested(held: String?, at frame: CGRect, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void) {
        linkAddressing = LinkAddressing(id: (linkAddressing?.id ?? 0) + 1, frame: frame, held: held, choose: choose, end: end)
    }

    private func askAddress(held: String?, at frame: CGRect, choose: @escaping @MainActor (String?) -> Void) {
        linkAddressRequested(held: held, at: frame, choose: choose, end: {})
    }

    /// The address given for the words, or nil for none.
    package func setLinkAddress(_ address: WebAddress?) {
        guard let asked = linkAddressing else { return }
        linkAddressing = nil
        asked.choose(address?.url.absoluteString)
        asked.end()
    }

    package func dismissLinkAddressing() {
        guard let asked = linkAddressing else { return }
        linkAddressing = nil
        asked.end()
    }

    private func relink(_ words: TypedLink, on page: PageID, to link: String?) {
        guard !binding.surface.isStrokeInFlight else { return }
        binding.edit { notebook.relink(on: page, layer: words.layer, cell: words.cell, stretch: words.stretch, to: link) }
    }

    /// Words that open `address`, as a text box of their own where Insert
    /// puts a link: `words`, or the address itself when they are none.
    package func addLink(to address: WebAddress, saying words: String) async {
        guard !isWhiteboard else { return }
        await contentChange { () throws(FormatFault) in
            try notebook.addLinkedText(Self.said(words, of: address), opening: address.url.absoluteString, typing: linkedStyle, on: notebook.currentPageID)
        }
    }

    private static func said(_ words: String, of address: WebAddress) -> String {
        let said = words.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return said.isEmpty ? address.whole : said
    }

    private var linkedStyle: TextStyle { palette.typing.style.unlinked.highlighted(nil).with(underline: false, color: TextStyle.linkBlue) }

    // MARK: A link to a page, edited

    package func retarget(_ link: LinkEditing, to target: LinkTarget) {
        guard target != link.target else { return }
        binding.edit { _ = notebook.retargetLink(link.layer, on: link.page, to: target) }
    }

    /// Words that open `address`, where the link was.
    package func replace(_ link: LinkEditing, with address: WebAddress, saying words: String) async {
        guard !isWhiteboard else { return }
        await contentChange { () throws(FormatFault) in
            try notebook.replaceLink(link.layer, on: link.page, with: Self.said(words, of: address), opening: address.url.absoluteString, typing: linkedStyle)
        }
    }

    package func remove(_ link: LinkEditing) {
        binding.edit { _ = notebook.deleteLayer(link.layer, on: link.page) }
    }
}
