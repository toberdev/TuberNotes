import CoreGraphics
import Foundation
import SwiftUI
import TNFormat
import TNLibrary
import TNModel
import TNRender

/// A template being made, or a saved one being changed, before it is kept.
/// Nothing saved changes until it is.
struct TemplateDraft: Equatable, Identifiable {
    let id = UUID()
    /// The saved template this changes; nil when it will be a new one.
    var original: SavedTemplate?
    var name = ""
    var paper: PageTemplate
    /// The page its artwork was drawn for.
    var size: PageGeometry?
    /// What it prints, when the library does not have it yet.
    var asset: TemplateAsset?
    /// The PDF its artwork is a page of, while another can still be chosen.
    var source: TemplateSource?

    /// Whether anything about it would be lost.
    func differs(from opened: TemplateDraft) -> Bool {
        name != opened.name || paper != opened.paper || source?.page != opened.source?.page
    }
}

/// A PDF whose page is being chosen for a template.
struct TemplateSource: Equatable {
    let pdf: Data
    let pageCount: Int
    var page: Int
}

/// A picture or a PDF as the start of a template: the bytes to keep and the
/// page they fill. Decoding and drawing are off the main actor.
enum TemplateImport {
    /// As wide as Letter, in the picture's own shape. One no page can have
    /// goes on Letter, where it is printed whole. One that is mostly white is
    /// taken for a page, whose white is the paper's; any other is taken for
    /// a photo, and keeps its colors.
    static func image(_ data: Data, named name: String) async -> TemplateDraft? {
        await Task.detached(priority: .userInitiated) { () -> TemplateDraft? in
            guard let image = ImageImport.normalize(data) else { return nil }
            let ref = AssetRef(id: AssetID(), format: .heic), width = PageGeometry.letter.width
            let own = PageGeometry(width: width, height: width * Double(image.size.height) / Double(image.size.width))
            return TemplateDraft(
                name: name,
                paper: PageTemplate(.blank, artwork: TemplateArtwork(asset: ref, keepsColors: !ImageImport.isMostlyWhite(image.heic))),
                size: own.isWithinBounds ? own : .letter,
                asset: TemplateAsset(ref: ref, data: image.heic)
            )
        }.value
    }

    /// One page of a PDF. The template keeps that page alone, so a page made
    /// on it does not carry the rest of a textbook.
    static func pdf(_ data: Data, page: Int = 0, named name: String) async -> TemplateDraft? {
        await Task.detached(priority: .userInitiated) { () -> TemplateDraft? in
            guard let source = PDFSource(data: data), let single = source.single(page: page) else { return nil }
            let ref = AssetRef(id: AssetID(), format: .pdf)
            return TemplateDraft(
                name: name,
                paper: PageTemplate(.blank, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0)),
                size: single.geometry.isWithinBounds ? single.geometry : .letter,
                asset: TemplateAsset(ref: ref, data: single.data),
                source: source.pageCount > 1 ? TemplateSource(pdf: data, pageCount: source.pageCount, page: page) : nil
            )
        }.value
    }
}

/// Draws templates that print something, in the pickers: what they print is
/// a draft's, the library's or the open notebook's, looked for in that
/// order.
@MainActor
final class TemplateArt {
    let renderer: Renderer
    private let assets: Assets

    init(library: any AssetReading, notebook: (any AssetReading)? = nil) {
        assets = Assets(stores: [library, notebook].compactMap(\.self))
        renderer = Renderer(assets: assets)
    }

    /// Before the draft is shown, so its picture finds it.
    func offer(_ asset: TemplateAsset?) async {
        if let asset { await assets.offer(asset) }
    }

    private actor Assets: AssetReading {
        private let stores: [any AssetReading]
        private var offered: [AssetRef: Data] = [:]

        init(stores: [any AssetReading]) { self.stores = stores }

        func offer(_ asset: TemplateAsset) { offered[asset.ref] = asset.data }

        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data {
            if let data = offered[ref] { return data }
            for store in stores {
                if let data = try? await store.readAsset(ref) { return data }
            }
            throw .invalidWrite("no template prints \(ref.fileName)")
        }
    }
}

extension EnvironmentValues {
    /// Set by whatever shows templates; without it one that prints
    /// something is drawn without its print.
    @Entry var templateArt: TemplateArt?
}
