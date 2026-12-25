import SwiftUI
import TNRender

struct BackgroundRemovalOptions: Codable, Equatable, Sendable {
    var model: BackgroundRemoval.Choice = .auto
    var adjustments = BackgroundRemoval.Settings()

    var isValid: Bool {
        BackgroundRemoval.Settings.toleranceRange.contains(adjustments.tolerance) && (0...8).contains(adjustments.feather)
    }
}

extension BackgroundRemoval.Choice {
    var title: String {
        switch self {
        case .auto: "Automatic"
        case .bria: "Detailed cutout"
        case .lightweight: "Quick cutout"
        case .slide: "Solid backgrounds"
        case .appleVision: "System cutout"
        }
    }

    var detail: String {
        switch self {
        case .auto: "Chooses a model for this iPad"
        case .bria: "BRIA RMBG 2.0"
        case .lightweight: "U²-NetP"
        case .slide: "Color matching for slides and diagrams"
        case .appleVision: "Apple Vision"
        }
    }
}

struct BackgroundModelPicker: View {
    let label: String
    @Binding var choice: BackgroundRemoval.Choice
    let installedBRIA: Bool
    var resolved: BackgroundRemoval.Choice?
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: Spacing.s) {
                modelLabel(choice, detail: choice == .auto ? resolved?.detail : nil)
                IconView(.choose)
                    .font(Macaron.title(.caption))
                    .foregroundStyle(Macaron.cutoutSecondaryText)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue("\(choice.title), \(choice.detail)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(BackgroundRemoval.Choice.allCases, id: \.self) { model in
                    let available = model != .bria || installedBRIA
                    Button {
                        choice = model
                        open = false
                    } label: {
                        HStack(spacing: Spacing.m) {
                            modelLabel(model, detail: available ? nil : "\(model.detail) · Download in Settings")
                            Spacer(minLength: Spacing.s)
                            if model == choice {
                                IconView(.check)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44)
                        .padding(.vertical, Spacing.xs)
                        .padding(.horizontal, Macaron.inset)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model == choice ? .isSelected : [])
                    .disabled(!available)
                }
            }
            .padding(.vertical, Spacing.s)
            .frame(idealWidth: Macaron.cutoutModelPickerWidth)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func modelLabel(_ model: BackgroundRemoval.Choice, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(model.title)
                .font(Macaron.body(.subheadline))
            Text(detail ?? model.detail)
                .font(Macaron.body(.caption))
                .foregroundStyle(Macaron.cutoutSecondaryText)
        }
        .multilineTextAlignment(.leading)
    }
}

/// Preview changes stay with that image. Settings writes the same values as
/// defaults for the next image.
struct BackgroundAdjustmentControls: View {
    @Binding var adjustments: BackgroundRemoval.Settings
    let showsInteriorProtection: Bool
    var sideBySide = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if sideBySide {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Spacing.xl) { sliders }
                    VStack(spacing: Spacing.s) { sliders }
                }
            } else {
                VStack(spacing: Spacing.s) { sliders }
            }
            if showsInteriorProtection {
                Toggle(isOn: $adjustments.protectInterior) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Protect interior content")
                            .font(Macaron.body(.subheadline))
                        Text("Only removes matching colors connected to the image edges.")
                            .font(Macaron.body(.caption))
                            .foregroundStyle(Macaron.cutoutSecondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var sliders: some View {
        BackgroundNumberSlider(label: "Tolerance", value: $adjustments.tolerance,
                               range: BackgroundRemoval.Settings.toleranceRange, step: 1)
        BackgroundNumberSlider(label: "Edge feather", value: $adjustments.feather, range: 0...8, step: 0.25)
    }
}

private struct BackgroundNumberSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    @Environment(\.locale) private var locale
    @FocusState private var editing: Bool
    @State private var draft: String?
    @ScaledMetric(relativeTo: .body) private var fieldWidth = Macaron.cutoutValueWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(Macaron.body(.footnote))
                .accessibilityHidden(true)
            HStack(spacing: Spacing.s) {
                Slider(value: $value, in: range, step: step)
                    .frame(minWidth: Spacing.xxl, minHeight: 44)
                    .accessibilityLabel(label)
                    .accessibilityValue(formatted(value))
                TextField(label, text: Binding(get: { draft ?? formatted(value) }, set: { update($0) }))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .keyboardType(step == 1 ? .numberPad : .decimalPad)
                    .focused($editing)
                    .frame(width: fieldWidth)
                    .frame(minHeight: 44)
                    .accessibilityLabel("\(label) value")
                    .onSubmit { editing = false }
                if editing {
                    Button {
                        editing = false
                    } label: {
                        IconView(.check)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Done")
                }
            }
            if let draft, parsed(draft) == nil {
                Text("Enter a value from \(formatted(range.lowerBound)) to \(formatted(range.upperBound)).")
                    .font(Macaron.body(.caption))
                    .foregroundStyle(Macaron.cutoutSecondaryText)
            }
        }
        .onChange(of: editing) { _, editing in
            if !editing { draft = nil }
        }
    }

    private func formatted(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    private func parsed(_ input: String) -> Double? {
        let normalized = input.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard let number = Double(normalized), range.contains(number),
              step != 1 || number.rounded() == number else { return nil }
        return number
    }

    private func update(_ input: String) {
        draft = input
        if let number = parsed(input), number != value { value = number }
    }
}

struct BackgroundRemovalSettings: View {
    @Environment(Workspace.self) private var workspace
    @State private var installedSize: Int64?
    @State private var downloadID: UUID?
    @State private var transfer: Task<Void, Never>?
    @State private var received: Int64 = 0
    @State private var preparing = false
    @State private var canceling = false
    @State private var refusal: String?

    var body: some View {
        SettingsTrayGroup(title: "Background removal") {
            HStack(spacing: Spacing.m) {
                Text("Default model")
                    .font(Macaron.body(.body))
                    .accessibilityHidden(true)
                Spacer(minLength: Spacing.s)
                BackgroundModelPicker(label: "Default model", choice: Binding(get: { availableDefault }, set: {
                    var options = workspace.backgroundRemovalOptions
                    options.model = $0
                    workspace.app.chooseBackgroundRemoval(options)
                }), installedBRIA: installedSize != nil)
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, Spacing.s)
            if let installedSize {
                SettingsButtonRow(title: "Remove detailed cutout download", detail: "BRIA RMBG 2.0 · \(size(installedSize)) installed",
                                  role: .destructive) {
                    Task { await remove() }
                } accessory: { EmptyView() }
            } else if downloadID != nil {
                downloadProgress
            } else {
                SettingsButtonRow(title: "Download detailed cutout",
                                  detail: "BRIA RMBG 2.0 · \(size(BriaModelStore.downloadSize)) · Noncommercial use") {
                    let id = UUID()
                    received = 0
                    preparing = false
                    canceling = false
                    refusal = nil
                    downloadID = id
                    transfer = Task { await download(id) }
                } accessory: { IconView(.download) }
            }
            if let refusal {
                Text(refusal)
                    .font(Macaron.body(.footnote))
                    .padding(Macaron.inset)
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                BackgroundAdjustmentControls(adjustments: Binding(get: { workspace.backgroundRemovalOptions.adjustments }, set: {
                    var options = workspace.backgroundRemovalOptions
                    options.adjustments = $0
                    workspace.app.chooseBackgroundRemoval(options)
                }), showsInteriorProtection: true)
                Text("Interior protection applies to Solid backgrounds.")
                    .font(Macaron.body(.caption))
                    .foregroundStyle(Macaron.cutoutSecondaryText)
            }
            .padding(SettingsMetrics.rowInset)
        }
        .task { installedSize = await BriaModelStore.shared.installedSize() }
        .onDisappear { transfer?.cancel() }
    }

    private var downloadProgress: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(progressTitle)
                        .font(Macaron.body(.body))
                    Text("\(size(received)) of \(size(BriaModelStore.downloadSize))")
                        .font(Macaron.body(.caption))
                        .monospacedDigit()
                        .foregroundStyle(Macaron.cutoutSecondaryText)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    canceling = true
                    transfer?.cancel()
                }
                .frame(minHeight: 44)
                .disabled(canceling)
            }
            if preparing {
                ProgressView()
                    .accessibilityLabel("Preparing BRIA RMBG 2.0")
            } else {
                ProgressView(value: Double(received), total: Double(BriaModelStore.downloadSize))
                    .accessibilityLabel("Downloading BRIA RMBG 2.0")
            }
        }
        .padding(SettingsMetrics.rowInset)
    }

    private var progressTitle: String {
        if canceling { return "Canceling download…" }
        return preparing ? "Preparing detailed cutout" : "Downloading detailed cutout"
    }

    private var availableDefault: BackgroundRemoval.Choice {
        let model = workspace.backgroundRemovalOptions.model
        return model == .bria && installedSize == nil ? .auto : model
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func download(_ id: UUID) async {
        defer {
            downloadID = nil
            transfer = nil
        }
        do {
            try await BriaModelStore.shared.download { progress in
                Task { @MainActor in
                    guard id == downloadID, !canceling else { return }
                    switch progress {
                    case .receiving(let bytes): received = max(received, bytes)
                    case .preparing:
                        received = BriaModelStore.downloadSize
                        preparing = true
                    }
                }
            }
            installedSize = await BriaModelStore.shared.installedSize()
        } catch {
            guard !Task.isCancelled else { return }
            refusal = "Couldn’t download the model. Check your connection and available storage, then try again."
        }
    }

    private func remove() async {
        refusal = nil
        do {
            try await BriaModelStore.shared.remove()
            installedSize = nil
        } catch {
            refusal = "Couldn’t remove the download. Try again."
        }
    }
}
