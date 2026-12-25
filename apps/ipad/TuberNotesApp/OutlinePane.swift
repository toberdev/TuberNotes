import SwiftUI
import TNEditor
import TNModel

/// The outline of the PDFs in a notebook, in the sidebar its pages are in:
/// every section by its title and the page it is on now, the one being read
/// marked. A tap goes there; the chevron opens and closes what is under it.
struct OutlinePane: View {
    let editor: EditorViewModel
    /// Under the last row, for the home indicator.
    let bottom: CGFloat

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var guide: NotebookGuide { editor.guide }

    var body: some View {
        let rows = guide.outline.shown(opened: guide.opened), marked = guide.marked
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { place, row in
                        if row.isHeading {
                            MacaronHeading(text: row.title)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(EdgeInsets(top: Spacing.l, leading: Spacing.m, bottom: Spacing.xs, trailing: Spacing.m))
                                .accessibilityAddTraits(.isHeader)
                                .background(theme.chrome.color)
                                .zIndex(Double(place))
                        } else {
                            OutlineRowView(row: row, isMarked: row.id == marked, isOpen: guide.opened.contains(row.id), follow: { editor.follow(row) }) {
                                withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) { guide.toggle(row.id) }
                            }
                            // On the pane's own ground, each over the one
                            // before it, so the rows below slide off what an
                            // entry opens on and back over it.
                            .background(theme.chrome.color)
                            .zIndex(Double(place))
                            .transition(.giveWay)
                        }
                    }
                }
                .padding(Spacing.s)
                .padding(.bottom, bottom)
            }
            .scrollIndicators(.hidden)
            .onAppear {
                guide.appeared()
                // After the rows the way to it opened are laid out.
                Task { if let marked = guide.marked { reader.scrollTo(marked, anchor: .center) } }
            }
            .onDisappear { guide.disappeared() }
            // The pages turned into another section: brought just into view,
            // and not when it is there already, so a row that was tapped
            // stays under the finger.
            .onChange(of: guide.section) { _, _ in
                guard let marked = guide.marked else { return }
                withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { reader.scrollTo(marked) }
            }
        }
    }
}

private struct OutlineRowView: View {
    let row: OutlineRow
    let isMarked: Bool
    let isOpen: Bool
    let follow: () -> Void
    let toggle: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How much further in each step is, and the most steps drawn: past
    /// them there would be no room for the words.
    private static let step: CGFloat = 16
    private static let mostSteps = 5
    private static let chevron: CGFloat = 28

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Color.clear.frame(width: CGFloat(min(row.depth, Self.mostSteps)) * Self.step, height: 0)
            mark
            Text(row.title)
                .font(row.depth == 0 ? Macaron.title(.subheadline) : Macaron.body(.subheadline))
                .foregroundStyle((row.page == nil && !row.hasInner ? theme.muted : theme.text).color)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let number = row.number {
                Text(verbatim: "\(number)")
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle((isMarked ? theme.text : theme.muted).color)
                    .fixedSize()
                    .padding(.leading, Spacing.s)
            }
        }
        .padding(.trailing, Spacing.m)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: 44)
        .background {
            RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                .fill(theme.heldWash)
                .opacity(isMarked ? 1 : 0)
        }
        .contentShape(.rect)
        .onTapGesture(perform: act)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isMarked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.number.map { "\(row.title), page \($0)" } ?? row.title)
        .accessibilityValue(row.hasInner ? isOpen ? "Open" : "Closed" : "")
        .accessibilityAddTraits(isMarked ? [.isButton, .isSelected] : row.page != nil || row.hasInner ? .isButton : .isStaticText)
        .accessibilityAction { act() }
        .accessibilityActions {
            if row.hasInner { Button(isOpen ? "Close" : "Open", action: toggle) }
        }
    }

    /// To its page, or, for one with none, open or closed in the motion the
    /// chevron has.
    private func act() {
        if row.page == nil, row.hasInner { toggle() } else { follow() }
    }

    /// The chevron, with a fingertip's room round it, or the space one
    /// takes, so every title at a depth lines up.
    @ViewBuilder private var mark: some View {
        if row.hasInner {
            IconView(.chevronRight)
                .font(Macaron.title(.caption))
                .foregroundStyle(theme.muted.color)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: Self.chevron)
                .contentShape(Rectangle().inset(by: -(44 - Self.chevron) / 2))
                .onTapGesture(perform: toggle)
        } else {
            Color.clear.frame(width: Self.chevron, height: 0)
        }
    }
}
