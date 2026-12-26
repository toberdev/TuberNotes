import SwiftUI
import TNAssistant
import TNModel
import UIKit

/// A place an answer points to, seen without leaving the page: the part of
/// the page it means, marked, and the way to it.
struct AskSourcePeek: View {
    let source: AskSource
    let reader: LibraryReader
    /// The notebook the answer was given in.
    let asker: NotebookID
    let onOpen: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Shown?
    @State private var failed = false

    private struct Shown {
        let image: UIImage
        /// The mark, in the picture's own points.
        let mark: CGRect?
        let size: CGSize
    }

    private static let width: CGFloat = 340
    private static let tallest: CGFloat = 300
    /// How much of the page round a passage is shown, in points.
    private static let around = 72.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                Text(source.name)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                Text("\(source.isBoard ? "Board" : "Page") \(source.pageNumber)")
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                Spacer(minLength: 0)
                Button(action: onOpen) {
                    Text(source.isBoard ? "Open board" : "Open page")
                        .font(Macaron.title(.footnote))
                        .foregroundStyle(theme.accent.color)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Spacing.l)
            picture
        }
        .frame(width: Self.width)
        .task { await draw() }
    }

    @ViewBuilder private var picture: some View {
        if let shown {
            Image(uiImage: shown.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if let mark = shown.mark {
                        GeometryReader { space in
                            let scale = space.size.width / shown.size.width
                            RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
                                .fill(NoteLayer.color.color.opacity(0.14))
                                .frame(width: mark.width * scale, height: mark.height * scale)
                                .offset(x: mark.minX * scale, y: mark.minY * scale)
                        }
                    }
                }
                .frame(maxHeight: Self.tallest)
                .background(theme.paper.color)
                .transition(.opacity)
                .accessibilityLabel("\(source.isBoard ? "Board" : "Page") \(source.pageNumber) of \(source.name)")
        } else {
            ZStack {
                if failed {
                    Text(source.isBoard ? "This board is gone" : "This page is gone")
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160)
        }
    }

    private func draw() async {
        // A width that is sharp here, whatever a provider would read.
        let limits = ImageLimits.claudeStandard
        let around = Self.around
        guard let whole = await reader.picture(of: source.notebook, page: source.pageNumber, region: nil, in: limits, for: asker), whole.page == source.page else {
            failed = true
            return
        }
        // All of a board is what is on it.
        let page = CGRect(x: whole.origin.x, y: whole.origin.y, width: Double(whole.width) / whole.scale, height: Double(whole.height) / whole.scale)
        let marked = source.region.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        // The page's full width, so the passage is where it is on the page. A
        // board can be too wide for that.
        let part = marked.map { mark in
            (source.isBoard ? mark.insetBy(dx: -around, dy: -around) : CGRect(x: 0, y: mark.minY - around, width: page.width, height: mark.height + 2 * around))
                .intersection(page)
        } ?? page
        guard let picture = await reader.picture(
            of: source.notebook, page: source.pageNumber,
            region: PageRect(x: part.minX, y: part.minY, width: part.width, height: part.height), in: limits, for: asker
        ), let image = UIImage(data: picture.png) else {
            failed = true
            return
        }
        withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) {
            shown = Shown(image: image, mark: marked?.offsetBy(dx: -part.minX, dy: -part.minY), size: part.size)
        }
    }
}
