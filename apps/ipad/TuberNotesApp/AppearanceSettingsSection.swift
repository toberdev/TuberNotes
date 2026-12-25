import SwiftUI
import TNModel

/// Settings' Appearance page: every theme as a picture of the app in it,
/// with following the system's light and dark under them, and how the
/// pages are drawn.
struct AppearanceSettingsPage: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        SettingsPageBody(title: SettingsPage.appearance.title) {
            SettingsTrayGroup(title: "Theme") {
                ThemeGrid()
                SettingsToggleRow(title: "Follow the system", isOn: followsSystem)
            }
            SettingsTrayGroup(title: "Pages", footer: "Photos and PDFs stay light.") {
                ForEach(PagesSetting.allCases, id: \.self) { setting in
                    SettingsChoiceRow(title: setting.title, isChosen: workspace.pages == setting) {
                        workspace.app.choosePages(setting)
                    }
                }
            }
        }
    }

    /// On, the system's light and dark; off, the theme on screen now, kept
    /// by name, so turning it off changes nothing until a theme is picked.
    private var followsSystem: Binding<Bool> {
        Binding {
            workspace.choice == .system
        } set: { follows in
            if follows {
                workspace.app.choose(.system)
            } else if let shown = Theme.presets.first(where: { $0.theme == workspace.theme }) {
                workspace.app.choose(.preset(shown.id))
            }
        }
    }
}

/// The themes, three across, each a picture of the editor in it: its
/// ground, its glass and a page with writing on it, drawn as the pages'
/// setting draws pages in that theme. Following the system checks the one
/// it's showing.
private struct ThemeGrid: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        PictureRow(columns: 3) {
            ForEach(Theme.presets, id: \.id) { preset in
                PictureChoice(name: preset.name, isChosen: isShown(preset)) {
                    workspace.app.choose(.preset(preset.id))
                } picture: {
                    PictureStage(size: ThemePicture.stage, theme: preset.theme) {
                        ThemePicture(pages: PictureScreen.pages(workspace.pages, in: preset.theme))
                    }
                }
            }
        }
    }

    private func isShown(_ preset: ThemePreset) -> Bool {
        switch workspace.choice {
        case .system: preset.theme == workspace.theme
        case .preset(let id): preset.id == id
        }
    }
}

extension PagesSetting {
    var title: String {
        switch self {
        case .matchApp: "Match the app"
        case .light: "Always light"
        case .dark: "Always dark"
        }
    }
}
