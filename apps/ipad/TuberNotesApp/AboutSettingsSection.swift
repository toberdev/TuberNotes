import SwiftUI
import TNCore

/// Settings' About page: which build this is.
struct AboutSettingsPage: View {
    var body: some View {
        SettingsPageBody(title: SettingsPage.about.title) {
            SettingsTrayGroup {
                SettingsRowFace(title: "Version") {
                    SettingsValue(text: Self.version)
                }
                .accessibilityElement(children: .combine)
                SettingsRowFace(title: "Build") {
                    SettingsValue(text: Self.build)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// `MARKETING_VERSION`, as the bundle carries it.
    private static var version: String { info("CFBundleShortVersionString") }

    /// `CURRENT_PROJECT_VERSION`, the number a crash report finds its
    /// archive by.
    private static var build: String { info("CFBundleVersion") }

    /// `project.yml` sets both, so a bundle without one is a broken build.
    private static func info(_ key: String) -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            TNPrecondition.fail("the app's bundle has no \(key)")
        }
        return value
    }
}
