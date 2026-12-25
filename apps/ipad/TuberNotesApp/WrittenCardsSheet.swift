import SwiftUI
import TNAssistant
import TNLibrary
import TNModel

/// A notebook a page of which cards may be made from, by the assistant.
struct CardsRequest: Identifiable, Equatable {
    let id: NotebookID
    let name: String
    let pages: [PageID]
    /// The page it opens on, by its place.
    var page: Int
}

/// Making cards from a page: which page, what the assistant made of it, and
/// which of those to keep. Nothing is saved until Save.
struct WrittenCardsSheet: View {
    let request: CardsRequest

    enum Phase: Equatable {
        case choosing
        case asking
        case made([WrittenCard])
        case failed(String)
    }

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var page: Int
    @State private var phase: Phase
    @State private var left: Set<UUID> = []
    @State private var asking: Task<Void, Never>?
    @State private var isSaving = false

    static let width: CGFloat = 560
    static let height: CGFloat = 600

    init(request: CardsRequest, phase: Phase = .choosing) {
        self.request = request
        _page = State(initialValue: request.page)
        _phase = State(initialValue: phase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Make cards from a page")
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                    .accessibilityAddTraits(.isHeader)
                Text(words)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .padding(MacaronRadius.sheetInset)
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: Self.height)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .interactiveDismissDisabled(kept > 0)
        .onDisappear { asking?.cancel() }
        .alert(workspace.cards.refusal ?? "", isPresented: Binding { workspace.cards.refusal != nil } set: { if !$0 { workspace.cards.refusal = nil } }) {
            Button("OK") { workspace.cards.refusal = nil }
        }
    }

    private var kept: Int {
        guard case .made(let cards) = phase else { return 0 }
        return cards.count { !left.contains($0.id) }
    }

    private var words: String {
        switch phase {
        case .choosing: "The page you choose is sent to the assistant. Nothing is saved until you say so."
        case .asking: "Reading page \(page + 1)…"
        case .made(let cards) where cards.isEmpty: "The assistant found nothing on page \(page + 1) to make cards of."
        case .made: "Tap a card to leave it out."
        case .failed(let why): why
        }
    }

    // MARK: What it shows

    @ViewBuilder private var content: some View {
        switch phase {
        case .choosing, .failed:
            VStack(spacing: Spacing.s) {
                CardPagePicture(notebook: request.id, number: page + 1)
                    .id(page)
                    .transition(.opacity)
                HStack(spacing: Spacing.m) {
                    step(-1, "Previous page", .chevronLeft)
                    Text("Page \(page + 1) of \(request.pages.count)")
                        .font(Macaron.body(.subheadline).monospacedDigit())
                        .foregroundStyle(theme.text.color)
                        .contentTransition(.numericText())
                        .frame(minWidth: 120)
                    step(1, "Next page", .chevronRight)
                }
            }
        case .asking:
            ProgressView()
                .controlSize(.large)
                .tint(theme.accent.color)
        case .made(let cards):
            ScrollView {
                VStack(spacing: Spacing.s) {
                    ForEach(cards) { card in row(card) }
                }
                .padding(Macaron.line)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func step(_ by: Int, _ name: String, _ icon: Icon) -> some View {
        Button { change { page += by } } label: {
            IconView(icon)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .disabled(!request.pages.indices.contains(page + by))
        .opacity(request.pages.indices.contains(page + by) ? 1 : 0.35)
        .accessibilityLabel(name)
    }

    private func row(_ card: WrittenCard) -> some View {
        let isKept = !left.contains(card.id), shape = RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
        return Button {
            change { if isKept { left.insert(card.id) } else { left.remove(card.id) } }
        } label: {
            HStack(alignment: .top, spacing: Spacing.m) {
                IconView(isKept ? .selected : .unselected)
                    .font(Macaron.body(.body))
                    .foregroundStyle((isKept ? theme.accent : theme.muted).color)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(card.question).font(Macaron.title(.subheadline)).foregroundStyle(theme.text.color)
                    Text(card.answer).font(Macaron.body(.subheadline)).foregroundStyle(theme.muted.color)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(shape.fill(theme.panel.color))
            .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
            .opacity(isKept ? 1 : 0.5)
            .contentShape(shape)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel("\(card.question) \(card.answer)")
        .accessibilityAddTraits(isKept ? .isSelected : [])
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: Spacing.m) {
            SheetButton(title: "Cancel", isPrimary: false) { dismiss() }.keyboardShortcut(.cancelAction)
            switch phase {
            case .choosing, .failed:
                SheetButton(title: "Make cards", icon: .quiz, action: ask)
            case .asking:
                EmptyView()
            case .made(let cards):
                if cards.isEmpty {
                    SheetButton(title: "Another page") { change { phase = .choosing } }
                } else {
                    SheetButton(title: kept == 1 ? "Save 1 card" : "Save \(kept) cards", icon: .cards) { save(cards) }
                        .disabled(kept == 0 || isSaving)
                        .opacity(kept == 0 ? 0.45 : 1)
                }
            }
        }
    }

    // MARK: Asking and keeping

    private func ask() {
        change { phase = .asking }
        asking = Task {
            let answer = await workspace.app.writeCards(fromPage: page + 1, of: request.id)
            guard !Task.isCancelled else { return }
            change {
                left = []
                switch answer {
                case .success(let cards): phase = .made(cards)
                case .failure(let why): phase = .failed(why.words)
                }
            }
        }
    }

    private func save(_ cards: [WrittenCard]) {
        guard !isSaving else { return }
        isSaving = true
        let place = request.pages.indices.contains(page) ? request.pages[page] : nil
        let kept = cards.filter { !left.contains($0.id) }.enumerated().compactMap { index, card in
            // In the order they were made.
            CardDraft(question: card.question, answer: card.answer, from: request.id, page: place).made(at: .now.addingTimeInterval(Double(index) / 1_000))
        }
        Task {
            if await workspace.cards.keep(kept, in: request.id) { dismiss() }
            isSaving = false
        }
    }

    private func change(_ act: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), act)
    }
}

/// A page to make cards from, as it is, small.
private struct CardPagePicture: View {
    let notebook: NotebookID
    let number: Int

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous))
                    .macaronSurface(theme.paper, radius: MacaronRadius.tile)
                    .padding(Spacing.xs)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            let made = await workspace.app.pagePicture(number, of: notebook).flatMap { UIImage(data: $0) }
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.fadeIn) { image = made }
        }
        .accessibilityElement()
        .accessibilityLabel("Page \(number)")
        .accessibilityAddTraits(.isImage)
    }
}
