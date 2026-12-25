import CoreGraphics
import Foundation
import Observation
import TNFormat
import TNModel
import TNRender

/// The flashcards of the library as last read, a deck for each notebook that
/// has some, and the sitting that goes through one (`Docs/Contract.md`, *A deck
/// is a notebook's cards*).
///
/// What a person does shows at once and is written after, in the order it was
/// done. A write that is refused is said, and what is held is read again.
@MainActor @Observable
package final class CardDesk {
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var writes: Task<Void, Never>?
    @ObservationIgnored private let now: @MainActor () -> Date
    /// A locked notebook's cards are asked only from inside it.
    @ObservationIgnored private let locks: NotebookLocks?

    /// What has the most due comes first, and keeps its place through a
    /// sitting.
    package private(set) var decks: [FlashcardDeck] = []
    /// The locked notebooks that have cards, by name. A deck of one is among
    /// `decks` only while its owner goes through it.
    package private(set) var locked: [LockedDeck] = []

    package struct LockedDeck: Identifiable, Equatable {
        package let id: NotebookID
        package let name: String

        package init(id: NotebookID, name: String) { (self.id, self.name) = (id, name) }
    }

    /// Whether the library has been looked through yet.
    package private(set) var hasRead = false
    /// The last refusal, until it is seen.
    package var refusal: String?
    /// Told whenever what is due may have changed.
    @ObservationIgnored package var onChange: (@MainActor () -> Void)?
    /// Told whenever another deck is gone through, or none.
    @ObservationIgnored package var onSit: (@MainActor () -> Void)?

    package init(store: LibraryStore, locks: NotebookLocks? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.store = store
        self.locks = locks
        self.now = now
    }

    package var hasCards: Bool { !decks.isEmpty || !locked.isEmpty }
    package func deck(_ id: NotebookID) -> FlashcardDeck? { decks.first { $0.id == id } }

    // MARK: Reading

    /// Every deck of the notebooks that are not in the trash.
    package func reload() async {
        await writes?.value
        do {
            let mark = locks?.mark ?? 0, items = try await store.listTree(under: "")
            locks?.learn(items, since: mark)
            var read: [FlashcardDeck] = [], shut: [LockedDeck] = []
            for item in items {
                guard let id = item.notebookID else { continue }
                let cards = try await store.cards(of: id)
                guard !cards.isEmpty else { continue }
                if item.isLocked { shut.append(LockedDeck(id: id, name: item.name)) }
                guard mayRead(id, item) else { continue }
                read.append(FlashcardDeck(
                    id: id, name: item.name, cards: cards, isWhiteboard: item.document == .whiteboard, pages: await store.pages(of: id, item.document)
                ))
            }
            // Something was done while it was being read: that is newer.
            guard writes == nil else { return }
            // One may have been locked since it was read.
            read.removeAll { locks?.mayRead($0.id) == false }
            locked = shut.filter { deck in !read.contains { $0.id == deck.id } && locks?.isLocked(deck.id) != false }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let time = now(), due = Dictionary(uniqueKeysWithValues: read.map { ($0.id, $0.queue(at: time).count) })
            let held = sitting == nil ? [:] : Dictionary(uniqueKeysWithValues: decks.enumerated().map { ($1.id, $0) })
            decks = read.sorted { a, b in
                let places = (held[a.id] ?? .max, held[b.id] ?? .max)
                guard places.0 == places.1 else { return places.0 < places.1 }
                return due[a.id]! == due[b.id]! ? a.name.localizedStandardCompare(b.name) == .orderedAscending : due[a.id]! > due[b.id]!
            }
            hasRead = true
            // Its deck went, or the card in front did.
            if let sitting, deck(sitting.deck) == nil { self.sitting = nil } else { settle() }
            onChange?()
        } catch {
            refusal = error.description
        }
    }

    private func mayRead(_ id: NotebookID, _ item: LibraryItem) -> Bool { locks?.mayRead(id) ?? !item.isLocked }
    /// The decks that count towards a figure shown outside their notebook.
    private var counted: [FlashcardDeck] { decks.filter { locks?.mayShow($0.id) ?? true } }

    // MARK: How much there is

    package func dueToday(in id: NotebookID) -> Int { deck(id)?.queue(at: now()).count ?? 0 }
    /// In every deck that is not locked.
    package var dueToday: Int { counted.reduce(0) { $0 + $1.queue(at: now()).count } }

    /// How many are due on each of the next `days`, today first, in every deck
    /// that is not locked, for the reminder.
    package func forecast(days: Int) -> [(day: StudyDay, count: Int)] {
        let today = StudyDay(now())
        let counts = counted.map { $0.forecast(days: days, from: today) }
        return (0..<days).map { n in (today.adding(n), counts.reduce(0) { $0 + $1[n] }) }
    }

    package func nextUp(in id: NotebookID?) -> (day: StudyDay, count: Int)? {
        let today = StudyDay(now()), all = decks.filter { id == nil || $0.id == id }.compactMap { $0.nextUp(after: today) }
        guard let first = all.map(\.day).min() else { return nil }
        return (first, all.filter { $0.day == first }.reduce(0) { $0 + $1.count })
    }

    // MARK: A sitting

    package struct Sitting: Equatable {
        package let deck: NotebookID
        /// Nil once the deck is done for today.
        package fileprivate(set) var card: Flashcard?
        package fileprivate(set) var isAnswerShown = false
        /// What was answered, last at the end, to be taken back.
        package fileprivate(set) var answered: [Answered] = []

        package struct Answered: Equatable {
            package let card: CardID
            package let review: ReviewID
        }
    }

    package private(set) var sitting: Sitting? {
        didSet { if sitting?.deck != oldValue?.deck { onSit?() } }
    }

    /// Through the cards of `id` due today; with none named, of the first deck
    /// with some.
    package func sit(with id: NotebookID? = nil) {
        guard let deck = id.flatMap(deck) ?? decks.first(where: { !$0.queue(at: now()).isEmpty }) ?? decks.first else {
            sitting = nil
            return
        }
        sitting = Sitting(deck: deck.id, card: deck.queue(at: now()).first)
    }

    package func rise() { sitting = nil }

    /// `notebooks` have locked: their cards are put away at once, and are no
    /// longer in front.
    package func putAway(_ notebooks: Set<NotebookID>) {
        let away = decks.filter { notebooks.contains($0.id) }
        guard !away.isEmpty else { return }
        decks.removeAll { notebooks.contains($0.id) }
        locked = (locked + away.map { LockedDeck(id: $0.id, name: $0.name) }).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let sitting, notebooks.contains(sitting.deck) { self.sitting = nil }
        onChange?()
    }

    package func showAnswer() { if sitting?.card != nil { sitting?.isAnswerShown = true } }

    /// When each answer to the card in front would bring it back.
    package func next(after answer: CardAnswer) -> CardStanding.Next? { sitting?.card?.standing.next(after: answer, at: now()) }

    /// Nothing before the answer is on screen: a second tap meant for the last
    /// card is no answer to this one.
    package func answer(_ answer: CardAnswer) {
        guard var sitting, let card = sitting.card, sitting.isAnswerShown else { return }
        let review = CardReview(answer, at: now())
        change(card.id, in: sitting.deck) { $0.reviews.append(review) }
        sitting.answered.append(Sitting.Answered(card: card.id, review: review.id))
        sitting.isAnswerShown = false
        // The one just answered is asked again only when nothing else is left.
        let queue = deck(sitting.deck)?.queue(at: now()) ?? []
        sitting.card = queue.first { $0.id != card.id } ?? queue.first
        self.sitting = sitting
        write { [store] () async throws(LibraryError) in try await store.answer(card.id, review, in: sitting.deck) }
    }

    package var canTakeBack: Bool { sitting?.answered.isEmpty == false }

    /// The last answer, undone: its card is in front again with its answer
    /// showing.
    package func takeBack() {
        guard var sitting, let last = sitting.answered.popLast() else { return }
        change(last.card, in: sitting.deck) { $0.reviews.removeAll { $0.id == last.review } }
        sitting.card = deck(sitting.deck)?.cards.first { $0.id == last.card }
        sitting.isAnswerShown = sitting.card != nil
        self.sitting = sitting
        write { [store] () async throws(LibraryError) in try await store.takeBack(last.review, in: sitting.deck) }
    }

    /// The card in front as it is held now, or the next when it is gone or is
    /// no longer asked.
    private func settle() {
        guard var sitting, let deck = deck(sitting.deck) else { return }
        let queue = deck.queue(at: now())
        if let card = sitting.card, let held = queue.first(where: { $0.id == card.id }) {
            sitting.card = held
        } else {
            sitting.card = queue.first
            sitting.isAnswerShown = false
        }
        guard sitting != self.sitting else { return }
        self.sitting = sitting
    }

    // MARK: The cards themselves

    /// `cards`, made or changed. Answers whether they were kept.
    @discardableResult
    package func keep(_ cards: [Flashcard], files: [AssetRef: Data] = [:], in notebook: NotebookID) async -> Bool {
        await writes?.value
        var kept = false
        do {
            for card in cards { kept = try await store.keep(card, files: files, in: notebook) }
            if !kept, !cards.isEmpty { refusal = "That notebook was deleted, so the card wasn't saved." }
        } catch {
            kept = false
            refusal = error.description
        }
        await reload()
        return kept
    }

    package func pause(_ card: Flashcard, _ isPaused: Bool, in notebook: NotebookID) {
        change(card.id, in: notebook) { $0.isPaused = isPaused }
        settle()
        write { [store] () async throws(LibraryError) in try await store.pause(card.id, isPaused, in: notebook) }
    }

    package func delete(_ card: Flashcard, in notebook: NotebookID) {
        if let at = decks.firstIndex(where: { $0.id == notebook }) { decks[at].cards.removeAll { $0.id == card.id } }
        sitting?.answered.removeAll { $0.card == card.id }
        settle()
        write { [store] () async throws(LibraryError) in try await store.delete(card.id, in: notebook) }
    }

    private func change(_ card: CardID, in notebook: NotebookID, _ body: (inout Flashcard) -> Void) {
        guard let deck = decks.firstIndex(where: { $0.id == notebook }), let at = decks[deck].cards.firstIndex(where: { $0.id == card }) else { return }
        body(&decks[deck].cards[at])
    }

    private func write(_ act: @escaping () async throws(LibraryError) -> Void) {
        let before = writes
        writes = Task { [weak self] in
            await before?.value
            do throws(LibraryError) { try await act() } catch { self?.refuse(error) }
        }
        let last = writes
        Task { [weak self] in
            await last?.value
            if self?.writes == last { self?.writes = nil }
        }
        onChange?()
    }

    private func refuse(_ error: LibraryError) {
        refusal = error.description
        Task { await reload() }
    }

    /// Once everything done is written.
    package func settled() async { await writes?.value }

    // MARK: Pictures

    /// A side of a card as a picture, and where in the card's own points it
    /// lies.
    package struct Face: Equatable {
        package let image: CGImage
        package let part: CGRect
    }

    @ObservationIgnored private var renderers: [NotebookID: Renderer] = [:]
    @ObservationIgnored private let faces: NSCache<NSString, HeldFace> = {
        let cache = NSCache<NSString, HeldFace>()
        cache.countLimit = 60
        return cache
    }()

    private final class HeldFace {
        let drawing: ElementDrawing
        let face: Face
        init(_ drawing: ElementDrawing, _ face: Face) {
            self.drawing = drawing
            self.face = face
        }
    }

    /// `drawing`, one side of a card of `notebook`, at `scale` pixels a point.
    /// `files` are what it shows that the notebook does not have yet.
    package func face(
        of drawing: ElementDrawing, in notebook: NotebookID, scale: CGFloat, appearance: PageAppearance, called name: String, files: [AssetRef: Data] = [:]
    ) async -> Face? {
        let key = "\(name) \(scale) \(appearance.isDark)" as NSString
        if let held = faces.object(forKey: key), held.drawing == drawing { return held.face }
        let kept = NotebookStore(space: store.space, notebookID: notebook)
        let renderer = files.isEmpty ? renderers[notebook] ?? Renderer(assets: kept) : Renderer(assets: CardFiles(kept: kept, files: files))
        if files.isEmpty { renderers[notebook] = renderer }
        guard let (image, part) = await renderer.picture(of: drawing, scale: scale, appearance: appearance) else { return nil }
        let face = Face(image: image, part: part)
        faces.setObject(HeldFace(drawing, face), forKey: key)
        return face
    }
}

/// A notebook's files, and those a card brings.
private struct CardFiles: AssetReading {
    let kept: NotebookStore
    let files: [AssetRef: Data]

    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data {
        if let data = files[ref] { return data }
        return try await kept.readAsset(ref)
    }
}

extension Flashcard {
    /// What is on a card made from tape once its strips are lifted.
    package var lifted: ElementDrawing {
        let strips = Set(question.layers.filter { $0.tape != nil }.map(\.id))
        return ElementDrawing(
            ink: Ink(strokes: question.ink.strokes + answer.ink.strokes).inOrder, layers: (question.layers + answer.layers).stacked.lifting(strips)
        )
    }
}
