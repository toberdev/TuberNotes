import SwiftUI
import TNModel
import TNRender

/// Settings' Search page: what handwriting is read as, when, and how much of
/// the library a search can find so far.
struct SearchSettingsPage: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        SettingsPageBody(title: SettingsPage.search.title) {
            SettingsTrayGroup(title: "Reading handwriting", footer: "Pages are read on this iPad, while you aren't writing.") {
                SettingsLinkRow(title: "Languages", value: ReadingLanguages.summary(of: workspace.reading), route: .readingLanguages)
                SettingsToggleRow(title: "Read older notebooks only while charging", isOn: onlyWhileCharging)
            }
            SettingsTrayGroup(title: "Your library") {
                PagesReadRow(ahead: workspace.readingAhead)
                if workspace.spotlight.isThere {
                    SettingsToggleRow(title: "Show in Spotlight", isOn: Binding { workspace.spotlight.isOn } set: { workspace.spotlight.turn($0) })
                }
            }
        }
    }

    private var onlyWhileCharging: Binding<Bool> {
        Binding {
            workspace.reading.oldOnlyWhileCharging
        } set: { isOn in
            var reading = workspace.reading
            reading.oldOnlyWhileCharging = isOn
            workspace.app.chooseReading(reading)
        }
    }
}

/// How many of the library's pages have been read, as a bar while some have
/// not, and what the rest wait for.
private struct PagesReadRow: View {
    let ahead: ReadAhead

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isWhole: Bool { ahead.readPages >= ahead.pages }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRowFace(title: "Pages read") {
                if ahead.isCounted {
                    Text(isWhole ? ahead.pages.formatted() : "\(ahead.readPages.formatted()) of \(ahead.pages.formatted())")
                        .font(Macaron.body(.body).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .contentTransition(.numericText())
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            if ahead.isCounted, !isWhole {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    ProgressView(value: Double(ahead.readPages), total: Double(max(1, ahead.pages)))
                        .tint(theme.accent.color)
                    if let wait = ahead.wait {
                        Text(wait.sentence)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, SettingsMetrics.rowInset)
                .padding(.bottom, Spacing.l)
                .transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: ahead.readPages)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: isWhole)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: ahead.wait)
        .accessibilityElement(children: .combine)
    }
}

/// The languages the person writes, chosen from the ones something on this
/// iPad reads. None chosen is the iPad's own.
struct ReadingLanguagesPage: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let reading = workspace.reading
        SettingsPageBody(title: "Languages") {
            SettingsTrayGroup(footer: "Changing languages reads your pages again. Search keeps working while it does.") {
                SettingsChoiceRow(
                    title: "Match iPad", detail: ReadingLanguages.names(of: ReadingOptions().languagesRead), isChosen: reading.languages.isEmpty
                ) { choose([]) }
            }
            SettingsTrayGroup {
                ForEach(ReadingLanguages.all, id: \.self) { language in
                    SettingsChoiceRow(title: ReadingLanguages.name(of: language), isChosen: reading.languages.contains(language)) {
                        // The last one taken off is the iPad's own again.
                        choose(reading.languages.contains(language) ? reading.languages.filter { $0 != language } : reading.languages + [language])
                    }
                }
            }
        }
    }

    private func choose(_ languages: [String]) {
        var reading = workspace.reading
        reading.languages = languages
        workspace.app.chooseReading(reading)
    }
}

@MainActor
enum ReadingLanguages {
    /// Every language read on this iPad, from the pen's movement or from a
    /// picture of it, by name.
    static let all: [String] = {
        let known = Set((StrokeReader.knownLanguages + TextRecognizer.knownLanguages).map(\.written))
        return known.sorted { name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending }
    }()

    /// Chinese by its script, which is what sets one apart, not by where it
    /// is written.
    static func name(of language: String) -> String {
        let whole = Locale.Language(identifier: Locale.Language(identifier: language).maximalIdentifier)
        let script = whole.script.flatMap { ["Hans", "Hant"].contains($0.identifier) ? $0 : nil }
        let identifier = script.map { "\(whole.languageCode?.identifier ?? language)-\($0.identifier)" } ?? language
        return Locale.current.localizedString(forIdentifier: identifier) ?? language
    }

    static func names(of languages: [String]) -> String { languages.map(name).formatted(.list(type: .and)) }

    static func summary(of reading: ReadingOptions) -> String { names(of: reading.languagesRead) }
}

extension ReadingOptions {
    /// The languages pages are read in that something here reads.
    @MainActor var languagesRead: [String] {
        let known = Set(ReadingLanguages.all)
        return readLanguages.map(\.written).filter(known.contains)
    }
}
