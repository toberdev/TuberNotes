import SwiftUI
import TNModel

/// Settings' Editor page: which layout the editor's chrome takes, and,
/// for the top row, what its tabs do once there are more than fit. Each
/// choice is a picture of the editor laid out that way. A tap writes the
/// preference whole.
///
/// How the editor looks and turns comes first, then the lasso. Background
/// removal's numbers are last, since few people ever change them.
///
/// The tabs' choice is the top row's alone, since Classic's tabs run the
/// width of the screen and scroll, so it shows only while the top row is
/// chosen.
struct EditorSettingsPage: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsPageBody(title: SettingsPage.editor.title) {
            SettingsTrayGroup(title: "Layout") {
                // One above the other, each the card's width: the whole top
                // of the screen is the picture, and side by side it would be
                // too small to read.
                PictureRow {
                    ForEach(EditorLayout.allCases, id: \.self) { layout in
                        PictureChoice(name: layout.name, isChosen: workspace.editorChrome.layout == layout) {
                            arrange { $0.layout = layout }
                        } picture: {
                            PictureStage(size: EditorPicture.layoutStage, theme: workspace.theme) {
                                EditorPicture(layout: layout, placement: workspace.arrangement[layout], pages: pages)
                            }
                        }
                    }
                }
            }
            if workspace.editorChrome.layout == .topRow {
                SettingsTrayGroup(title: "When the tabs don't fit") {
                    // Side by side: only the row's leading end differs.
                    PictureRow(columns: 2) {
                        ForEach(TabOverflow.allCases, id: \.self) { overflow in
                            PictureChoice(name: overflow.name, isChosen: workspace.editorChrome.tabOverflow == overflow) {
                                arrange { $0.tabOverflow = overflow }
                            } picture: {
                                PictureStage(size: EditorPicture.overflowStage, theme: workspace.theme) {
                                    EditorPicture(layout: .topRow, overflow: overflow, placement: workspace.arrangement[.topRow], pages: pages)
                                }
                            }
                        }
                    }
                }
                .transition(.appear(reduced: reduceMotion))
            }
            SettingsTrayGroup(title: "Page scrolling") {
                SettingsMenuRow(title: "Direction", value: workspace.scrolling.direction.title) {
                    Picker("Direction", selection: scrollingOption(\.direction, in: workspace)) {
                        ForEach(PageScrolling.Direction.allCases, id: \.self) { direction in
                            Text(direction.title).tag(direction)
                        }
                    }
                }
                SettingsMenuRow(title: "Page turning", value: workspace.scrolling.turning.title) {
                    Picker("Page turning", selection: scrollingOption(\.turning, in: workspace)) {
                        ForEach(PageScrolling.Turning.allCases, id: \.self) { turning in
                            Text(turning.title).tag(turning)
                        }
                    }
                }
                SettingsToggleRow(title: "Stop at the edge", isOn: scrollingOption(\.stopsAtEdge, in: workspace))
                SettingsToggleRow(title: "Room past the end", isOn: scrollingOption(\.hasRoomPastEnd, in: workspace))
                SettingsToggleRow(title: "Pull to add page", isOn: scrollingOption(\.pullsToAddPage, in: workspace))
                SettingsToggleRow(title: "Show page number", isOn: chromeOption(\.showsPageNumber, in: workspace))
            }
            SettingsTrayGroup(title: "Lasso", footer: "Higher sensitivity also selects items near the outline.") {
                SettingsMenuRow(title: "Selection sensitivity", value: workspace.lassoOptions.sensitivity.title) {
                    Picker("Selection sensitivity", selection: lassoOption(\.sensitivity, in: workspace)) {
                        ForEach(LassoSensitivity.allCases, id: \.self) { sensitivity in
                            Text(sensitivity.title).tag(sensitivity)
                        }
                    }
                }
                SettingsToggleRow(title: "Line up items", isOn: lassoOption(\.linesUp, in: workspace))
            }
            CalendarSettings(desk: workspace.calendars)
            BackgroundRemovalSettings()
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.editorChrome.layout)
        .task { await workspace.calendars.refresh() }
    }

    private var pages: PageAppearance {
        PictureScreen.pages(workspace.pages, in: workspace.theme)
    }

    private func arrange(_ change: (inout EditorChromeOptions) -> Void) {
        var next = workspace.savedEditorChrome
        change(&next)
        workspace.app.arrangeEditor(next)
    }
}

extension PageScrolling.Direction {
    var title: String {
        switch self {
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        }
    }
}

extension PageScrolling.Turning {
    var title: String {
        switch self {
        case .onePage: "Snap"
        case .continuous: "Continuous"
        }
    }
}

extension EditorLayout {
    var name: String {
        switch self {
        case .topRow: "Top row"
        case .classic: "Classic"
        }
    }
}

extension TabOverflow {
    var name: String {
        switch self {
        case .switcher: "Switcher"
        case .strip: "Strip"
        }
    }
}

private extension LassoSensitivity {
    var title: String {
        switch self {
        case .off: "Outline only"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }
}

extension View {
    func scrollingOption<Value>(_ field: WritableKeyPath<PageScrolling, Value>, in workspace: Workspace) -> Binding<Value> {
        Binding {
            workspace.scrolling[keyPath: field]
        } set: { value in
            var next = workspace.scrolling
            next[keyPath: field] = value
            workspace.app.chooseScrolling(next)
        }
    }

    func chromeOption<Value>(_ field: WritableKeyPath<EditorChromeOptions, Value>, in workspace: Workspace) -> Binding<Value> {
        Binding {
            workspace.savedEditorChrome[keyPath: field]
        } set: { value in
            var next = workspace.savedEditorChrome
            next[keyPath: field] = value
            workspace.app.arrangeEditor(next)
        }
    }

    func lassoOption<Value>(_ field: WritableKeyPath<LassoOptions, Value>, in workspace: Workspace) -> Binding<Value> {
        Binding {
            workspace.lassoOptions[keyPath: field]
        } set: { value in
            var options = workspace.lassoOptions
            options[keyPath: field] = value
            workspace.app.chooseLassoOptions(options)
        }
    }
}
