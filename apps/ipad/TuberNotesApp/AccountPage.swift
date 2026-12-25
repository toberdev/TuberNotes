import SwiftUI
import TNSync

/// Backup & sync's TuberNotes page: signing in, having this iPad let in by one
/// that syncs already, and then the iPads on the account.
struct AccountPage: View {
    @Environment(Workspace.self) private var workspace
    @State private var isSigningOut = false
    @State private var isDeleting = false
    @State private var isStartingOver = false
    @State private var password = ""
    @State private var removing: LinkStorage.Other?

    private var cloud: CloudSync { workspace.cloud }
    private var account: AccountDesk { workspace.cloud.account }

    var body: some View {
        SettingsPageBody(title: CloudKind.tuberNotes.name) {
            if let connection = cloud.connection(.tuberNotes), cloud.faults[.tuberNotes] != .signedOut {
                if cloud.faults[.tuberNotes] == .unapproved { unapproved } else { syncing(connection) }
                leaving
            } else {
                AccountForm()
            }
        }
        .alert("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { other in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await account.remove(other) } }
        } message: { _ in
            Text("It's signed out and stops syncing. Notebooks already on it stay there.")
        }
        .alert("Remove your other iPads?", isPresented: $isStartingOver) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await account.startOver() } }
        } message: {
            Text("They're signed out and stop syncing. Notebooks already on them stay there. Syncing starts again from this iPad.")
        }
        .alert("Sign out?", isPresented: $isSigningOut) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out", role: .destructive) { Task { await cloud.disconnect(.tuberNotes) } }
        } message: {
            Text("This iPad stops syncing. Its notebooks stay here.")
        }
        .alert("Delete your account?", isPresented: $isDeleting) {
            SecureField("Password", text: $password).textContentType(.password)
            Button("Cancel", role: .cancel) { password = "" }
            Button("Delete", role: .destructive) {
                let typed = password
                password = ""
                Task { _ = await account.delete(password: typed) }
            }
        } message: {
            Text("All your iPads stop syncing. Their notebooks stay on them. Enter your password to delete the account.")
        }
    }

    // MARK: Not let in yet

    @ViewBuilder private var unapproved: some View {
        SettingsTrayGroup(title: "Choose an iPad that already syncs", footer: joiningWords) {
            ForEach(account.status.others) { other in
                SettingsButtonRow(title: other.name, detail: Self.detail(other)) { Task { await account.join(other) } } accessory: {
                    if account.joining?.other.key == other.key { ProgressView().controlSize(.small) } else if other.isOpen { SettingsChevron() }
                }
                .disabled(!other.isOpen || account.joining != nil)
            }
        }
        .task {
            // The other one may be opened any moment.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if account.joining == nil, !Task.isCancelled { cloud.runNow(.tuberNotes) }
            }
        }
        SettingsTrayGroup {
            SettingsButtonRow(title: "I don't have another iPad") { isStartingOver = true } accessory: { EmptyView() }
                .disabled(account.joining != nil || account.isWorking)
        }
    }

    private var joiningWords: String? {
        switch account.joining {
        case .waiting(let other)?: "Waiting for \(other.name)."
        case .reaching(let other)?: "Connecting to \(other.name)."
        case nil: account.problem ?? (account.status.others.contains(where: \.isOpen) ? nil : "Open TuberNotes on it first.")
        }
    }

    private static func detail(_ other: LinkStorage.Other) -> String {
        other.isOpen ? "Open now" : "Last open \(other.seen.formatted(.relative(presentation: .named)))"
    }

    // MARK: Syncing

    @ViewBuilder private func syncing(_ connection: CloudRecord.Connection) -> some View {
        let isRunning = cloud.activity[.tuberNotes] != nil
        SettingsTrayGroup(footer: trouble) {
            SettingsButtonRow(title: "Sync now", detail: status(connection)) { cloud.runNow(.tuberNotes) } accessory: {
                if isRunning { ProgressView().controlSize(.small) }
            }
            .disabled(isRunning)
        }
        SettingsTrayGroup(
            title: "iPads",
            footer: "Changes wait up to 14 days for an iPad that isn't open. New photos and PDFs sync while both are open. This isn't a backup."
        ) {
            DeviceNameRow(title: "This iPad")
            ForEach(account.status.others) { other in
                SettingsRowFace(title: other.name, detail: Self.detail(other)) {
                    Menu {
                        Button("Remove", icon: .trash, role: .destructive) { removing = other }
                    } label: {
                        IconView(.more)
                            .font(Macaron.title(.subheadline))
                            .frame(width: SettingsMetrics.row, height: SettingsMetrics.row)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Actions for \(other.name)")
                }
            }
        }
    }

    private var trouble: String? {
        if let fault = cloud.faults[.tuberNotes] { return CloudWords.fault(fault, .tuberNotes) }
        return cloud.incomplete[.tuberNotes] ?? 0 > 0 ? "Some changes are only on an iPad that isn't open. Open TuberNotes on it." : nil
    }

    private func status(_ connection: CloudRecord.Connection) -> String? {
        switch cloud.activity[.tuberNotes] {
        case .running(let done, let count)? where count > 0: "Syncing \(min(done + 1, count)) of \(count)"
        case .running?, .restoring?: "Checking for changes"
        case nil: connection.finished.map { "Last synced \($0.formatted(.relative(presentation: .named)))" }
        }
    }

    // MARK: The account

    private var leaving: some View {
        SettingsTrayGroup(title: "Account", footer: cloud.faults[.tuberNotes] == .unapproved ? nil : account.problem) {
            if !account.status.email.isEmpty {
                SettingsRowFace(title: "Email") { SettingsValue(text: account.status.email) }
            }
            SettingsButtonRow(title: "Sign out") { isSigningOut = true } accessory: { EmptyView() }
            SettingsButtonRow(title: "Delete account", role: .destructive) { isDeleting = true } accessory: { EmptyView() }
        }
        .disabled(account.isWorking)
    }
}

/// An email address and a password, and the way to an account.
private struct AccountForm: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.openURL) private var openURL
    @State private var email = ""
    @State private var password = ""

    private var account: AccountDesk { workspace.cloud.account }

    var body: some View {
        SettingsTrayGroup(title: "Sync between your iPads", footer: footer) {
            TextField("Email", text: $email, prompt: prompt("Email"))
                .keyboardType(.emailAddress).textContentType(.username).settingsField()
            SecureField("Password", text: $password, prompt: prompt("Password"))
                .textContentType(.password).onSubmit(signIn).settingsField()
        }
        SettingsTrayGroup { DeviceNameRow() }
        SettingsTrayGroup {
            SettingsButtonRow(title: "Sign in", action: signIn) { if account.isWorking { ProgressView().controlSize(.small) } }
                .disabled(!isReady)
            if let page = account.signUpPage {
                SettingsButtonRow(title: "Create an account") { openURL(page) } accessory: { SettingsChevron() }
            }
        }
    }

    private var isReady: Bool { email.contains("@") && !password.isEmpty && !account.isWorking }

    private var footer: String? {
        account.problem ?? workspace.cloud.faults[.tuberNotes].map { CloudWords.fault($0, .tuberNotes) }
    }

    private func prompt(_ words: String) -> Text { Text(words).foregroundStyle(theme.faint.color) }

    private func signIn() {
        guard isReady else { return }
        Task { await account.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password) }
    }
}
