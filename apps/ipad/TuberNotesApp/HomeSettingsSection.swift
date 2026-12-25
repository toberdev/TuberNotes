import SwiftUI
import TNLibrary
import TNModel

/// Settings' Home page: how Home is arranged, each arrangement a picture
/// of Home laid out that way; then what a double tap on New makes, and the
/// reminder to review.
struct HomeSettingsPage: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingsPageBody(title: SettingsPage.home.title) {
            SettingsTrayGroup(title: "Layout") {
                // One above the other, each the card's width, so the bars
                // and the covers read.
                PictureRow {
                    ForEach(LibraryPresentation.allCases, id: \.self) { presentation in
                        PictureChoice(
                            name: presentation.name,
                            isChosen: workspace.browser.options.presentation == presentation
                        ) {
                            workspace.browser.options.presentation = presentation
                        } picture: {
                            PictureStage(size: HomePicture.stage, theme: workspace.theme, metrics: .regular) {
                                HomePicture(
                                    presentation: presentation,
                                    pages: PictureScreen.pages(workspace.pages, in: workspace.theme)
                                )
                            }
                        }
                    }
                }
            }
            SettingsTrayGroup(title: "New") {
                SettingsMenuRow(
                    title: "Double-tap New",
                    value: workspace.browser.options.newDoubleTap.title,
                    symbol: .tap
                ) {
                    Picker("Double-tap New", selection: Bindable(workspace.browser).options.newDoubleTap) {
                        ForEach(NewDoubleTap.allCases, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            if workspace.library.locks.hasLocked { locking }
            // As on Home: there once there is a card.
            if workspace.cards.hasCards { review }
            if workspace.widgets.hasWidgets { WidgetsLine() }
        }
    }

    private var locking: some View {
        let desk = workspace.lockDesk
        return SettingsTrayGroup(title: "Locked notebooks") {
            SettingsMenuRow(title: LockAgain.heading, value: desk.locks.again.title, symbol: .lock) {
                Picker(LockAgain.heading, selection: Binding { desk.locks.again } set: { again in Task { await desk.choose(again) } }) {
                    ForEach(LockAgain.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
        }
    }

    private var review: some View {
        let reminder = workspace.reminder
        return SettingsTrayGroup(title: "Review", footer: reminder.words) {
            SettingsToggleRow(title: "Remind me", symbol: .timer, isOn: Binding { reminder.isOn } set: { reminder.turn($0) })
            if reminder.isOn {
                SettingsRowFace(title: "At") {
                    DatePicker("At", selection: Binding { reminder.time } set: { reminder.set($0) }, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
            }
            if reminder.isRefused, let settings = StudyReminder.settings {
                SettingsButtonRow(title: "Open Settings", symbol: .settings) { openURL(settings) } accessory: { EmptyView() }
            }
        }
    }
}

/// How a widget is put on the Home Screen, which nothing in the app can do.
struct WidgetsLine: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        Text("To add a widget, touch and hold your Home Screen, tap Edit, then Add Widget.")
            .font(Macaron.body(.caption))
            .foregroundStyle(theme.muted.color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MacaronRadius.trayInset + SettingsMetrics.rowInset)
    }
}

extension LibraryPresentation {
    var name: String {
        switch self {
        case .tabs: "Tabs"
        case .sidebar: "Sidebar"
        case .inspector: "Inspector"
        }
    }
}
