import SwiftUI
import TNAssistant
import TNModel

/// Settings' Assistant page: the accounts questions go out on, one group
/// per provider, and the model asked.
///
/// OpenAI's group signs in to a ChatGPT plan by the route OpenAI documents
/// for an app like this one, and Claude's says its plan isn't available
/// (`Docs/Contract.md`, *The assistant*). Each has a key of its own, kept
/// in the keychain, entered in a sheet of its own. Nothing imitates a
/// provider's own app or borrows its sign-in.
struct AssistantSettingsPage: View {
    @Environment(Workspace.self) private var workspace
    @State private var keySheet: KeySheet? = Self.launchKeySheet

    var body: some View {
        SettingsPageBody(title: SettingsPage.assistant.title) {
            SettingsTrayGroup(title: ProviderID.openAI.name, footer: workspace.access.chatGPT?.problem.map(ChatGPTRows.words)) {
                if let plan = workspace.access.chatGPT {
                    ChatGPTRows(plan: plan)
                }
                KeyRow(provider: .openAI) { keySheet = KeySheet(provider: .openAI) }
            }
            SettingsTrayGroup(title: ProviderID.claude.name) {
                SettingsRowFace(title: "Claude subscription", isMuted: true) {
                    SettingsValue(text: "Not available")
                }
                .accessibilityElement(children: .combine)
                KeyRow(provider: .claude) { keySheet = KeySheet(provider: .claude) }
            }
            ModelGroup()
            AskMemoryGroup()
            AskPermissionsGroup()
        }
        .sheet(item: $keySheet) { sheet in
            KeyEntrySheet(provider: sheet.provider)
        }
        .alert(
            "You're using your ChatGPT plan",
            isPresented: Binding(
                get: { workspace.access.chatGPT?.welcomePending == true },
                set: { if !$0 { workspace.access.chatGPT?.dismissWelcome() } }
            )
        ) {
            Button("OK") { workspace.access.chatGPT?.dismissWelcome() }
        } message: {
            Text("GPT answers in TuberNotes come from your ChatGPT plan. You can manage usage in ChatGPT's settings.")
        }
    }

    /// Which key's sheet is up.
    struct KeySheet: Identifiable {
        let provider: ProviderID
        var id: ProviderID { provider }
    }

    private static var launchKeySheet: KeySheet? {
        switch LaunchScene.current.settingsShot {
        case .claudeKey?: KeySheet(provider: .claude)
        case .openAIKey?: KeySheet(provider: .openAI)
        default: nil
        }
    }
}

/// The ChatGPT plan's rows: Continue with ChatGPT, or the account signed
/// in, with what it spends and the way out.
private struct ChatGPTRows: View {
    let plan: ChatGPTPlan

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch plan.status {
        case .signedOut:
            SettingsRowFace(title: "ChatGPT plan") {
                HStack(spacing: Macaron.columnGap) {
                    if plan.isRegistered { moreMenu }
                    ContinueWithChatGPTButton { workspace.app.continueWithChatGPT(.continuing) }
                }
            }
        case .signingIn, .signingOut:
            SettingsRowFace(title: "ChatGPT plan", detail: plan.status == .signingIn ? "Signing in" : "Signing out") {
                HStack(spacing: Macaron.columnGap) {
                    ProgressView().controlSize(.small)
                    ContinueWithChatGPTButton(isEnabled: false) {}
                }
            }
        case .signedIn(let account):
            SettingsRowFace(
                title: account.email ?? account.name ?? "ChatGPT account",
                detail: account.planUsage ? "ChatGPT plan" : "Plan usage not allowed"
            ) {
                EmptyView()
            }
            .accessibilityElement(children: .combine)
            if account.planUsage {
                SettingsButtonRow(title: "Manage usage") {
                    openURL(ChatGPTAuthority.usage)
                } accessory: {
                    OutboundGlyph()
                }
            } else {
                SettingsButtonRow(title: "Allow plan usage") {
                    workspace.app.continueWithChatGPT(.allowingPlanUsage)
                } accessory: {
                    EmptyView()
                }
            }
            SettingsButtonRow(title: "Sign out", role: .destructive) {
                workspace.app.signOutOfChatGPT()
            } accessory: {
                EmptyView()
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Use another ChatGPT account", icon: .addAccount) {
                workspace.app.continueWithChatGPT(.anotherAccount)
            }
        } label: {
            IconView(.more)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.muted.color)
                .frame(width: SettingsMetrics.row, height: SettingsMetrics.row)
                .contentShape(.rect)
        }
        .accessibilityLabel("More sign-in choices")
    }

    /// What went wrong, then what to do about it.
    static func words(_ problem: SignInProblem) -> String {
        switch problem {
        case .declined: "Sign-in was declined on ChatGPT's page."
        case .stateMismatch: "That reply was for another sign-in, so it was ignored. Try again."
        case .clientChanged: "ChatGPT replied for another registration, so it was ignored. Try again."
        case .registrationIncomplete: "ChatGPT didn't finish registering TuberNotes. Try again."
        case .differentAccount: "That's a different ChatGPT account. To switch, choose Use another ChatGPT account."
        case .tokenRejected(let reason): "ChatGPT's sign-in didn't check out: \(reason). Try again."
        case .refused(let code): "ChatGPT refused the sign-in (\(code)). Try again later."
        case .sessionEnded: "ChatGPT signed this iPad out. Continue with ChatGPT to sign in again."
        case .registrationGone: "ChatGPT no longer knows this iPad. Continue with ChatGPT to register it again."
        case .revocationUnconfirmed: "Signed out here, but ChatGPT didn't confirm. Disconnect TuberNotes in ChatGPT's settings."
        case .offline: "You're offline. Connect and try again."
        case .busy: "ChatGPT is busy. Try again shortly."
        case .broken(let reason): "The sign-in stopped: \(reason)."
        }
    }
}

/// OpenAI's sign-in button: its label, black on a light theme and white on
/// a dark one, as its guidelines draw it.
private struct ContinueWithChatGPTButton: View {
    var isEnabled = true
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            Text("Continue with ChatGPT")
                .font(Macaron.title(.subheadline))
                // macaron: one-off OpenAI's sign-in button is black or white, whatever the theme
                .foregroundStyle(theme.invertsMix ? Color.black : Color.white)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .frame(minHeight: Macaron.chip)
                // macaron: one-off OpenAI's sign-in button is black or white, whatever the theme
                .background(theme.invertsMix ? Color.white : Color.black, in: Capsule())
                .frame(minHeight: SettingsMetrics.row)
                .contentShape(.rect)
                .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A provider's key: whether one is added, opening the sheet that adds,
/// replaces or removes it.
private struct KeyRow: View {
    let provider: ProviderID
    let action: () -> Void

    @Environment(Workspace.self) private var workspace

    var body: some View {
        SettingsButtonRow(title: "API key", action: action) {
            HStack(spacing: Spacing.s) {
                SettingsValue(text: workspace.app.hasKey(for: provider) ? "Added" : "Not added")
                SettingsChevron()
            }
        }
        .accessibilityLabel("\(provider.name) API key")
        .accessibilityValue(workspace.app.hasKey(for: provider) ? "Added" : "Not added")
    }
}

/// The model questions are asked with, and, when it spends the ChatGPT
/// plan, that it does, with the way to its usage, as OpenAI's guidelines
/// ask wherever the model is chosen.
private struct ModelGroup: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.openURL) private var openURL

    var body: some View {
        let model = workspace.askPreferences.model
        SettingsTrayGroup(title: "Model") {
            SettingsMenuRow(title: "Ask with", value: model.name) {
                ForEach(ProviderID.allCases, id: \.self) { provider in
                    Section(provider.name) {
                        Picker(provider.name, selection: Binding(get: { model }, set: { workspace.app.chooseModel($0) })) {
                            ForEach(AskModel.offered(by: provider) + AskModel.offered(by: provider, earlier: true)) { offered in
                                Text(offered.name).tag(offered)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                }
            }
            SettingsMenuRow(title: "Effort", value: workspace.askPreferences.effort.name) {
                Picker("Effort", selection: Binding(get: { workspace.askPreferences.effort }, set: { workspace.app.chooseEffort($0) })) {
                    ForEach(model.efforts, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
            }
            if workspace.access.usesPlan(model.provider) {
                SettingsButtonRow(title: "Manage usage", detail: "Using ChatGPT plan") {
                    openURL(ChatGPTAuthority.usage)
                } accessory: {
                    OutboundGlyph()
                }
            }
        }
    }
}

/// The mark on a row that leaves the app for a web page.
private struct OutboundGlyph: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        IconView(.openOutside)
            .font(Macaron.title(.footnote))
            .foregroundStyle(theme.faint.color)
            .accessibilityHidden(true)
    }
}

/// A key's sheet: the field, masked, with Paste beside it; Save, which
/// keeps it in the keychain; and, once one is added, Remove key.
private struct KeyEntrySheet: View {
    let provider: ProviderID

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var refused = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                SettingsTrayGroup(footer: refused ? "The keychain didn't take the key. Try again." : nil) {
                    HStack(spacing: Macaron.columnGap) {
                        SecureField("Paste a key", text: $key, prompt: Text("Paste a key").foregroundStyle(theme.faint.color))
                            .font(Macaron.body(.subheadline))
                            .foregroundStyle(theme.text.color)
                            .tint(theme.accent.color)
                            .textContentType(.password)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($isFocused)
                            .onSubmit(save)
                            .accessibilityLabel("\(provider.name) API key")
                        PasteButton(payloadType: String.self) { pasted in
                            if let first = pasted.first { key = first }
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonBorderShape(.capsule)
                        .tint(theme.accent.color)
                    }
                    .padding(.horizontal, SettingsMetrics.rowInset)
                    .frame(minHeight: SettingsMetrics.row)
                }
                if workspace.app.hasKey(for: provider) {
                    SettingsTrayGroup {
                        SettingsButtonRow(title: "Remove key", role: .destructive) {
                            workspace.app.removeKey(for: provider)
                            dismiss()
                        } accessory: {
                            EmptyView()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(SettingsMetrics.margin)
            .background(theme.chrome.color)
            .navigationTitle("\(provider.name) API key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(trimmed.isEmpty)
                }
            }
        }
        .tint(theme.accent.color)
        .presentationSizing(.form)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationDetents([.height(workspace.app.hasKey(for: provider) ? 260 : 190)])
        .onAppear { isFocused = true }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        workspace.app.saveKey(trimmed, for: provider)
        if workspace.app.hasKey(for: provider) {
            dismiss()
        } else {
            refused = true
        }
    }
}
