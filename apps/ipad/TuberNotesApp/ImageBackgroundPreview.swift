import SwiftUI
import TNCore
import TNEditor
import TNModel
import TNRender

struct ImageBackgroundPreview: View {
    let editor: EditorViewModel
    let request: ImageBackgroundRequest
    @Environment(\.windowSafeTop) private var windowSafeTop
    @Environment(\.editorSafeArea) private var safeArea
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var choice: BackgroundRemoval.Choice
    @State private var settings: BackgroundRemoval.Settings
    @State private var installedBRIA = false
    /// The whole photo, and what is seen of it, which is what is shown here.
    @State private var source: (layer: ImageLayer, data: Data, image: CGImage, seen: CGImage)?
    @State private var matte: BackgroundRemoval.Matte?
    @State private var rendered: (request: RenderRequest, preview: BackgroundRemoval.Preview, seen: CGImage)?
    @State private var comparison = Comparison.result
    @State private var keyboard: CGFloat = 0
    @State private var resized = false
    @State private var controlsHeight = Macaron.cutoutInitialControlsHeight
    @State private var expanded = false
    @State private var controlsVisible = false
    @State private var leaving = false
    @State private var applying = false
    @State private var refusal: String?

    init(editor: EditorViewModel, request: ImageBackgroundRequest, defaults: BackgroundRemovalOptions) {
        self.editor = editor
        self.request = request
        _choice = State(initialValue: defaults.model)
        _settings = State(initialValue: defaults.adjustments)
    }

    private enum Comparison: String, CaseIterable {
        case original = "Original"
        case result = "Result"
    }

    private struct RenderRequest: Equatable {
        let matte: UUID
        let settings: BackgroundRemoval.Settings
    }

    private var renderRequest: RenderRequest? {
        matte.map { RenderRequest(matte: $0.id, settings: settings) }
    }

    private var preview: BackgroundRemoval.Preview? { rendered?.preview }

    var body: some View {
        GeometryReader { viewport in
            ZStack {
                Rectangle()
                    .fill(.regularMaterial)
                    .overlay(Macaron.cutoutShade)
                    .opacity(expanded ? 1 : 0)
                    .ignoresSafeArea()
                    .onTapGesture { if !applying && keyboard == 0 { close() } }
                VStack(spacing: Spacing.m) {
                    actions
                        .opacity(controlsVisible ? 1 : 0)
                        .allowsHitTesting(controlsVisible && !leaving)
                        .accessibilityHidden(!controlsVisible)
                    GeometryReader { art in
                        artwork(in: art, viewport: viewport)
                    }
                    ScrollView {
                        controls
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { controlsHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: Macaron.cutoutControlsWidth)
                    .frame(height: min(controlsHeight, max(0, viewport.size.height - keyboard) * (keyboard > 0 ? 0.65 : 0.48)))
                    .opacity(controlsVisible ? 1 : 0)
                    .allowsHitTesting(controlsVisible && !leaving)
                    .accessibilityHidden(!controlsVisible)
                }
                .padding(.top, MacaronGlass.top(belowSafeArea: windowSafeTop) + Spacing.s)
                .padding(.leading, safeArea.leading + Macaron.inset)
                .padding(.trailing, safeArea.trailing + Macaron.inset)
                .padding(.bottom, max(safeArea.bottom, keyboard) + Spacing.m)
            }
            .background {
                KeyboardReader { height, animated in
                    withAnimation(animated ? MacaronCurve.keyboard : nil) { keyboard = height }
                }
            }
            .onChange(of: viewport.size) { _, _ in resized = true }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.isModal)
        .task { installedBRIA = await BriaModelStore.shared.installedURL() != nil }
        .task(id: choice) { await makeMatte(using: choice) }
        .task(id: renderRequest) {
            if let renderRequest { await render(renderRequest) }
        }
        .task(id: applying) { if applying { await apply() } }
    }

    private var actions: some View {
        HStack {
            Button(role: .cancel) { close() } label: {
                Text("Cancel").frame(minHeight: 44)
            }
            .buttonStyle(.glass)
            .disabled(applying)
            Spacer()
            Button {
                comparison = .result
                applying = true
            } label: {
                Text(applying ? "Applying…" : "Apply").frame(minHeight: 44)
            }
            .buttonStyle(.glassProminent)
            .disabled(applying || preview == nil || rendered?.request != renderRequest)
        }
    }

    @ViewBuilder private func artwork(in geometry: GeometryProxy, viewport: GeometryProxy) -> some View {
        if let image = source?.seen, geometry.size.width > 0, geometry.size.height > 0 {
            let showingResult = comparison == .result && preview != nil
            let shown = showingResult ? rendered?.seen ?? image : image
            let window = viewport.frame(in: .global)
            let art = geometry.frame(in: .global).offsetBy(dx: -window.minX, dy: -window.minY)
            let fit = min(art.width / CGFloat(image.width), art.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
            let destination = CGRect(x: art.midX - size.width / 2, y: art.midY - size.height / 2,
                                     width: size.width, height: size.height)
            let source = request.placement
            let placement = CGAffineTransform(a: source.a, b: source.b, c: source.c, d: source.d,
                                              tx: source.tx - window.minX, ty: source.ty - window.minY)
            let usesFlight = !reduceMotion && !resized && placement.a * placement.d != placement.b * placement.c
            CutoutFlight(image: leaving ? shown : image, from: placement, to: destination,
                         viewport: viewport.size, returning: leaving, progress: expanded || !usesFlight ? 1 : 0) {
                Image(decorative: shown, scale: 1)
                    .resizable()
                    .frame(width: destination.width, height: destination.height)
                    .background { if showingResult { transparencyGrid } }
                    .overlay {
                        if expanded && preview == nil && refusal == nil && !reduceMotion { shimmer }
                    }
                    .overlay(alignment: .bottom) {
                        if expanded && preview == nil && refusal == nil {
                            HStack(spacing: Spacing.s) {
                                ProgressView()
                                Text("Removing background…")
                                    .font(Macaron.body(.footnote))
                            }
                            .padding(.horizontal, Spacing.m)
                            .padding(.vertical, Spacing.s)
                            .glassEffect()
                            .padding(Spacing.s)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .position(x: destination.midX, y: destination.midY)
                    .accessibilityLabel(showingResult ? "Image with background removed" : "Original image")
            }
            .frame(width: viewport.size.width, height: viewport.size.height)
            .position(x: viewport.size.width / 2 - art.minX, y: viewport.size.height / 2 - art.minY)
            .opacity(usesFlight || expanded ? 1 : 0)
            .allowsHitTesting(false)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.l) {
                    modelPicker
                    Spacer(minLength: 0)
                    comparisonTabs
                        .frame(maxWidth: Macaron.cutoutModelPickerWidth)
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    modelPicker
                    comparisonTabs
                }
            }
            BackgroundAdjustmentControls(adjustments: $settings, showsInteriorProtection: choice == .slide, sideBySide: true)
                .disabled(applying)
            if let refusal {
                Text(refusal)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(Macaron.cutoutSecondaryText)
            }
        }
    }

    private var modelPicker: some View {
        BackgroundModelPicker(label: "Background removal model", choice: Binding(get: { choice }, set: { next in
            guard choice != next else { return }
            matte = nil
            rendered = nil
            refusal = nil
            comparison = .result
            choice = next
        }), installedBRIA: installedBRIA, resolved: preview?.model)
        .disabled(applying)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var comparisonTabs: some View {
        Picker("Preview", selection: $comparison) {
            ForEach(Comparison.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
        }
        .pickerStyle(.segmented)
        .frame(minHeight: 44)
        .disabled(preview == nil || applying)
    }

    private var shimmer: some View {
        TimelineView(.animation) { time in
            Canvas { context, size in
                let phase = time.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: Motion.cutoutShimmer) / Motion.cutoutShimmer
                let band = size.width * 0.40
                let tilt = size.height * 0.24
                let x = (size.width + band + tilt) * phase - band - tilt / 2
                let gradient = Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: Macaron.cutoutScanShadow, location: 0.32),
                    .init(color: Macaron.cutoutScanHighlight, location: 0.62),
                    .init(color: .clear, location: 1),
                ])
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    gradient, startPoint: CGPoint(x: x, y: size.height / 2),
                    endPoint: CGPoint(x: x + band, y: size.height / 2 + band * 0.24)
                ))
            }
        }
        .accessibilityHidden(true)
    }

    private var transparencyGrid: some View {
        Canvas { context, size in
            let square = Spacing.m
            for row in 0..<Int(ceil(size.height / square)) {
                for column in 0..<Int(ceil(size.width / square)) where (row + column).isMultiple(of: 2) {
                    let rect = CGRect(x: CGFloat(column) * square, y: CGFloat(row) * square, width: square, height: square)
                    context.fill(Path(rect), with: .color(Macaron.transparencyTile))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func open() {
        // Lay out the canvas rect before changing it to the enlarged rect.
        Task { @MainActor in
            await Task.yield()
            guard !leaving else { return }
            withAnimation(flight) {
                expanded = true
            } completion: {
                guard !leaving else { return }
                withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { controlsVisible = true }
            }
        }
    }

    private func close() {
        guard !leaving else { return }
        leaving = true
        withAnimation(flight) {
            expanded = false
            controlsVisible = false
        } completion: {
            editor.dismissImageBackgroundRemoval()
        }
    }

    private var flight: Animation {
        MacaronCurve.motion(MacaronCurve.cutoutFlight, reduced: reduceMotion || resized)
    }

    private func makeMatte(using requested: BackgroundRemoval.Choice) async {
        if requested == .bria, await BriaModelStore.shared.installedURL() == nil {
            if !Task.isCancelled, requested == choice { choice = .auto }
            return
        }
        do {
            if source == nil {
                let (layer, data) = try await editor.imageForBackgroundRemoval(request)
                let image = try await BackgroundRemoval.shared.original(data, size: layer.naturalSize)
                try Task.checkCancellation()
                guard requested == choice else { return }
                source = (layer, data, image, await Self.seen(image, of: layer))
                open()
            }
            guard let source else { return }
            let result = try await BackgroundRemoval.shared.matte(source.image, using: requested)
            try Task.checkCancellation()
            guard requested == choice else { return }
            matte = result
        } catch {
            guard !Task.isCancelled, requested == choice else { return }
            if !expanded { open() }
            switch error {
            case BackgroundRemoval.Fault.imageTooLarge:
                refusal = "This image is too large to process. Resize it and try again."
            case BackgroundRemoval.Fault.briaNeedsMemory:
                refusal = "The detailed cutout model needs more memory. Try Quick cutout or System cutout."
            case BackgroundRemoval.Fault.noForeground:
                refusal = requested == .auto
                    ? "Couldn’t find a subject in this image. Try another image."
                    : "Couldn’t find a subject with this model. Try another model."
            default:
                refusal = "Couldn’t open this image. Close the preview and select it again."
            }
        }
    }

    private func render(_ next: RenderRequest) async {
        guard let source, let matte, next.matte == matte.id else { return }
        do {
            let result = try await BackgroundRemoval.shared.render(source.image, matte: matte, settings: next.settings)
            guard !Task.isCancelled, renderRequest == next else { return }
            let seen = await Self.seen(result.image, of: source.layer)
            guard !Task.isCancelled, renderRequest == next else { return }
            rendered = (next, result, seen)
            refusal = nil
        } catch {
            guard !Task.isCancelled, renderRequest == next else { return }
            refusal = "Couldn’t separate the background with these settings. Adjust the sliders or choose another model."
        }
    }

    private static func seen(_ whole: CGImage, of photo: ImageLayer) async -> CGImage {
        guard let crop = photo.crop else { return whole }
        return await Task.detached(priority: .userInitiated) { whole.cut(to: crop, of: photo.naturalSize) }.value ?? whole
    }

    private func apply() async {
        guard let source, let rendered, rendered.request == renderRequest else {
            applying = false
            return
        }
        refusal = nil
        do {
            let data = try await BackgroundRemoval.shared.encode(source.data, size: source.layer.naturalSize, using: rendered.preview)
            try Task.checkCancellation()
            try await editor.applyImageBackgroundRemoval(data, original: source.layer, request: request)
            close()
        } catch {
            guard !Task.isCancelled else { return }
            refusal = "Couldn’t replace the image. Check that it’s still unlocked and try again."
            applying = false
        }
    }
}
