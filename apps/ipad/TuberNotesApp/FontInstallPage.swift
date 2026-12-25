import SafariServices
import SwiftUI
import TNAssistant
import TNRender

/// Install on iPad: what will happen and where to tap, before anything does,
/// and then the font handed to Settings.
///
/// iPadOS takes a font for every app only as a configuration profile
/// (`FontProfile`), only from a browser, and only once the person has said
/// yes in Settings. So the app serves the profile to a Safari page of its
/// own, from this iPad to itself (`LoopbackServer`), and says the rest.
struct FontInstallPage: View {
    let name: String

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.openURL) private var openURL
    @State private var handOff: HandOff?
    @State private var isHandedOff = false
    @State private var refusal: String?

    var body: some View {
        SettingsPageBody(title: "Install on iPad") {
            Text("Other apps on this iPad can use \(name) once it's installed. You approve that in the Settings app.")
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, MacaronRadius.trayInset + SettingsMetrics.rowInset)
            SettingsTrayGroup(title: "To install") {
                step(1, "Tap Download, then Allow. Close the page.", "It asks about a profile from 127.0.0.1, which is this iPad.")
                step(2, "Open the Settings app and tap Profile Downloaded.", "It stays there for 8 minutes.")
                step(3, "Tap Install, enter your passcode, and tap Install each time it asks.", "It says the profile isn't signed. The profile holds only this font.")
            }
            HStack(spacing: Spacing.s) {
                LibraryActionButton(title: "Download", isPrimary: !isHandedOff) { Task { await start() } }
                if isHandedOff {
                    LibraryActionButton(title: "Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, MacaronRadius.trayInset + SettingsMetrics.rowInset)
            .animation(MacaronCurve.control, value: isHandedOff)
            SettingsTrayGroup(title: "To remove it from the iPad") {
                SettingsRowFace(title: "In the Settings app, open General, then VPN & Device Management. Tap \(FontProfile.title(of: name)), then Remove Profile.") { EmptyView() }
            }
        }
        .sheet(item: $handOff, onDismiss: { isHandedOff = true }) { handOff in
            SafariPage(address: handOff.address)
                .ignoresSafeArea()
                .onDisappear { handOff.server.close() }
        }
        .alert(refusal ?? "", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func step(_ number: Int, _ words: String, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(number, format: .number)
                .font(Macaron.title(.body))
                .monospacedDigit()
                .foregroundStyle(theme.muted.color)
                .frame(minWidth: SettingsMetrics.glyph)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(words).font(Macaron.body(.body)).foregroundStyle(theme.text.color)
                if let detail { Text(detail).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: SettingsMetrics.row)
        .accessibilityElement(children: .combine)
    }

    private func start() async {
        do {
            let profile = LoopbackReply(type: FontProfile.type, body: try await workspace.fonts.profile(of: name))
            let page = LoopbackReply.page(FontHandOff.page(for: name))
            let server = try await LoopbackServer.open { target in
                switch target {
                case "/": page
                case FontHandOff.path: profile
                default: nil
                }
            }
            handOff = HandOff(server: server, address: URL(string: "http://127.0.0.1:\(server.port)/")!)
        } catch {
            refusal = "\(name) couldn't be prepared. Try again."
        }
    }

    private struct HandOff: Identifiable {
        let id = UUID()
        let server: LoopbackServer
        let address: URL
    }
}

/// The page that hands a profile over. A browser asked for the profile
/// itself fetches it and shows nothing (iOS 27); one asked for a page that
/// leads there puts up the system's question.
enum FontHandOff {
    static let path = "/font.mobileconfig"

    static func page(for name: String) -> String {
        let shown = name.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
        return """
        <!doctype html><html lang="en"><head><meta charset="utf-8">\
        <meta name="viewport" content="width=device-width, initial-scale=1">\
        <meta http-equiv="refresh" content="0;url=\(path)">\
        <title>\(shown)</title><style>body{font:17px -apple-system,sans-serif;\
        margin:20vh auto;max-width:28em;padding:0 1.5em;text-align:center;color:#222}\
        a{color:inherit}@media(prefers-color-scheme:dark){body{background:#111;color:#eee}}</style></head>\
        <body><h1 style="font-size:22px;font-weight:600">\(shown)</h1>\
        <p>Tap Allow. Then close this page and open the Settings app.</p>\
        <p><a href="\(path)">Ask again</a></p></body></html>
        """
    }
}

/// Safari's own page inside the app, which keeps the app running while it
/// serves the profile.
private struct SafariPage: UIViewControllerRepresentable {
    let address: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: address) }
    func updateUIViewController(_ page: SFSafariViewController, context: Context) {}
}
