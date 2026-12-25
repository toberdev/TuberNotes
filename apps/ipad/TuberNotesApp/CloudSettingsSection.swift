import SwiftUI
import TNModel
import TNSync
import UniformTypeIdentifiers

/// Settings' Backup & sync page: the services, each with a page of its own,
/// then what holds for all of them, and the way in from GoodNotes and out to
/// it.
struct CloudSettingsPage: View {
    @Environment(Workspace.self) private var workspace
    @State private var isPickingGoodNotes = false

    var body: some View {
        let cloud = workspace.cloud, differences = workspace.library.importDifferences
        SettingsPageBody(title: SettingsPage.cloud.title) {
            SettingsTrayGroup {
                ForEach(CloudKind.allCases) { kind in
                    if cloud.isAvailable(kind) {
                        NavigationLink(value: SettingsRoute.cloud(kind)) {
                            SettingsRowFace(title: kind.name) {
                                HStack(spacing: Spacing.s) {
                                    CloudStatusValue(kind: kind)
                                    SettingsChevron()
                                }
                            }
                        }
                        .buttonStyle(SettingsRowStyle())
                    } else {
                        SettingsRowFace(title: kind.name, isMuted: true) { SettingsValue(text: "Not available") }
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            SettingsTrayGroup {
                DeviceNameRow()
                SettingsToggleRow(title: "Use cellular data", isOn: Binding(
                    get: { cloud.record.usesCellular }, set: { cloud.setUsesCellular($0) }
                ))
            }
            SettingsTrayGroup(footer: "Back up GoodNotes to a .zip, then choose it here. Your notebooks go in a new folder.") {
                SettingsButtonRow(title: "Import a GoodNotes backup") { isPickingGoodNotes = true } accessory: { SettingsChevron() }
                if differences.count > 0 {
                    SettingsLinkRow(title: ImportDifferencesPage.title, value: differences.count.formatted(), route: .importDifferences)
                }
            }
            SettingsTrayGroup(footer: "Puts all your notebooks in one .goodnotes.zip file.") {
                SettingsButtonRow(title: "Export to GoodNotes") { workspace.exportToGoodNotes() } accessory: { SettingsChevron() }
            }
        }
        .fileImporter(isPresented: $isPickingGoodNotes, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url): workspace.importNotebook(url)
            case .failure(let error): workspace.say("That file couldn't be read.", because: error)
            }
        }
        .task { await differences.refresh() }
    }
}

/// What the other iPads and a backup call this one. iPadOS tells an app only
/// that it is an iPad, so it is the person's to say.
struct DeviceNameRow: View {
    var title = "Name of this iPad"
    @Environment(Workspace.self) private var workspace
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        let cloud = workspace.cloud
        SettingsButtonRow(title: title) {
            name = cloud.record.deviceName
            isNaming = true
        } accessory: {
            SettingsValue(text: cloud.record.deviceName)
        }
        .alert("Name of this iPad", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { cloud.setDeviceName(name) }
        }
    }
}

/// A service's state in a word or two, at its row's end.
private struct CloudStatusValue: View {
    let kind: CloudKind
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let cloud = workspace.cloud
        if let connection = cloud.connection(kind) {
            if cloud.activity[kind] != nil { ProgressView().controlSize(.small) }
            else if cloud.faults[kind] != nil { SettingsValue(text: "Needs attention") }
            else { SettingsValue(text: connection.syncs ? "Syncing" : "On") }
        } else { SettingsValue(text: "Off") }
    }
}

/// One service: the way in, and once in, what it does, how it is encrypted
/// and what can be restored from it.
struct CloudServicePage: View {
    let kind: CloudKind

    @Environment(Workspace.self) private var workspace
    @State private var isPicking = false
    @State private var isDisconnecting = false
    @State private var sheet: CloudKeySheet.Purpose?
    @State private var backups: [CloudBackup]?
    @State private var restoring: CloudBackup?
    @State private var removing: CloudBackup?

    private var cloud: CloudSync { workspace.cloud }

    var body: some View {
        SettingsPageBody(title: kind.name) {
            if let connection = cloud.connection(kind) {
                connected(connection)
            } else if kind == .webDAV {
                WebDAVForm()
            } else {
                SettingsTrayGroup(footer: footer) {
                    SettingsButtonRow(title: kind == .iCloud ? "Choose a folder" : "Sign in", action: signIn) { EmptyView() }
                }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result { Task { await cloud.connect(folder: folder) } }
        }
        .sheet(item: $sheet) { CloudKeySheet(kind: kind, purpose: $0) }
        .alert("Disconnect \(kind.name)?", isPresented: $isDisconnecting) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { Task { await cloud.disconnect(kind) } }
        } message: {
            Text("Backups stop. What's already in \(kind.name) stays there.")
        }
        .alert("Restore \(restoring?.name ?? "")?", isPresented: isShowing($restoring), presenting: restoring) { backup in
            Button("Cancel", role: .cancel) {}
            Button("Restore") { Task { _ = await cloud.restore(backup, from: kind); await reload() } }
        } message: { _ in
            Text("Its notebooks are added to what's here. Its settings replace this iPad's.")
        }
        .alert("Delete \(removing?.name ?? "")?", isPresented: isShowing($removing), presenting: removing) { backup in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await cloud.remove(backup, from: kind); await reload() } }
        } message: { _ in
            Text("The backup is deleted from \(kind.name). The iPad it came from keeps its notebooks. This can't be undone.")
        }
        // Read again once a run or a change of key is done.
        .task(id: listKey) { await reload() }
    }

    private struct ListKey: Equatable { let finished: Date?, isConnected: Bool, isEncrypted: Bool }
    private var listKey: ListKey {
        ListKey(finished: cloud.connection(kind)?.finished, isConnected: cloud.isConnected(kind), isEncrypted: cloud.isEncrypted.contains(kind))
    }

    private func reload() async {
        guard cloud.isConnected(kind), cloud.faults[kind] != .locked, cloud.faults[kind] != .signedOut else {
            backups = nil
            return
        }
        backups = await cloud.backups(kind)
    }

    private func isShowing<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }

    private var footer: String? {
        if let fault = cloud.faults[kind] { return CloudWords.fault(fault, kind) }
        return kind == .iCloud ? "Pick any folder in iCloud Drive. A TuberNotes folder is made inside it." : nil
    }

    private func signIn() {
        if kind == .iCloud { isPicking = true } else { Task { await cloud.connect(kind) } }
    }

    @ViewBuilder private func connected(_ connection: CloudRecord.Connection) -> some View {
        SettingsTrayGroup(footer: cloud.faults[kind].map { CloudWords.fault($0, kind) } ?? incomplete) {
            switch cloud.faults[kind] {
            case .signedOut? where kind == .webDAV:
                SettingsButtonRow(title: "Enter password") { Task { await cloud.disconnect(kind) } } accessory: { EmptyView() }
            case .signedOut?:
                SettingsButtonRow(title: kind == .iCloud ? "Choose the folder" : "Sign in again", action: signIn) { EmptyView() }
            case .locked?:
                SettingsButtonRow(title: "Enter passphrase") { sheet = .unlock } accessory: { EmptyView() }
            case .encryptionTurnedOff?:
                SettingsButtonRow(title: "Encrypt it again") { Task { await cloud.answerTurnedOff(kind, encrypt: true) } } accessory: { EmptyView() }
                SettingsButtonRow(title: "Continue without encryption", role: .destructive) {
                    Task { await cloud.answerTurnedOff(kind, encrypt: false) }
                } accessory: { EmptyView() }
            default:
                SettingsButtonRow(title: "Back up now", detail: status(connection)) { cloud.runNow(kind) } accessory: {
                    if cloud.activity[kind] != nil { ProgressView().controlSize(.small) }
                }
                .disabled(cloud.activity[kind] != nil)
            }
        }
        SettingsTrayGroup(footer: connection.syncs ? "Changes appear on your other iPads that sync with \(kind.name)." : nil) {
            SettingsToggleRow(title: "Sync with other iPads", isOn: Binding(
                get: { connection.syncs }, set: { cloud.setSyncs($0, kind) }
            ))
            if !cloud.isEncrypted.contains(kind) {
                SettingsToggleRow(title: "PDF copies", isOn: Binding(
                    get: { connection.copiesPDFs }, set: { cloud.setCopiesPDFs($0, kind) }
                ))
            }
        }
        encryption
        restores
        SettingsTrayGroup {
            SettingsButtonRow(title: "Disconnect", role: .destructive) { isDisconnecting = true } accessory: { EmptyView() }
        }
    }

    private var incomplete: String? {
        switch cloud.incomplete[kind] ?? 0 {
        case 0: nil
        case 1: "One notebook hasn't fully arrived. It'll be tried again."
        case let count: "\(count) notebooks haven't fully arrived. They'll be tried again."
        }
    }

    private func status(_ connection: CloudRecord.Connection) -> String? {
        switch cloud.activity[kind] {
        case .running(let done, let count)? where count > 0: "Backing up \(min(done + 1, count)) of \(count)"
        case .running?: "Checking for changes"
        case .restoring?: "Restoring"
        case nil: connection.finished.map { "Last backed up \($0.formatted(.relative(presentation: .named)))" }
        }
    }

    @ViewBuilder private var encryption: some View {
        let isOn = cloud.isEncrypted.contains(kind)
        // Until the folder and this iPad agree on a key there is none to
        // change; the first row says what to do about it.
        if !CloudWords.needsPerson(cloud.faults[kind]) {
            SettingsTrayGroup(
                title: "End-to-end encryption",
                footer: isOn ? nil : "Without it, \(kind.name) can read what's in the backup."
            ) {
                if isOn {
                    SettingsButtonRow(title: "Change passphrase") { sheet = .change } accessory: { EmptyView() }
                    SettingsButtonRow(title: "Turn off encryption", role: .destructive) { sheet = .turnOff } accessory: { EmptyView() }
                } else {
                    SettingsButtonRow(title: "Turn on encryption") { sheet = .encrypt } accessory: { EmptyView() }
                }
            }
        }
    }

    @ViewBuilder private var restores: some View {
        if let backups, !backups.isEmpty {
            SettingsTrayGroup(title: "Backups") {
                ForEach(backups) { backup in
                    SettingsRowFace(title: backup.isThisDevice ? "\(backup.name) (this iPad)" : backup.name, detail: detail(backup)) {
                        Menu {
                            if !backup.isInClear {
                                Button("Restore", icon: .download) { restoring = backup }
                            }
                            if !backup.isThisDevice {
                                Button("Delete", icon: .trash, role: .destructive) { removing = backup }
                            }
                        } label: {
                            IconView(.more)
                                .font(Macaron.title(.subheadline))
                                .frame(width: SettingsMetrics.row, height: SettingsMetrics.row)
                                .contentShape(.rect)
                        }
                        .accessibilityLabel("Actions for \(backup.name)")
                    }
                }
            }
            let deleted = backups.flatMap(\.deleted).reduce(into: [CloudBackup.Deleted]()) { found, one in
                if !found.contains(where: { $0.id == one.id }) { found.append(one) }
            }
            if !deleted.isEmpty {
                SettingsTrayGroup(title: "Recently deleted") {
                    ForEach(deleted) { one in
                        SettingsButtonRow(title: one.name, detail: "Kept until \(one.until.formatted(date: .abbreviated, time: .omitted))") {
                            Task {
                                await cloud.restore(one, from: kind)
                                await reload()
                            }
                        } accessory: { SettingsValue(text: "Restore") }
                    }
                }
            }
        }
    }

    private func detail(_ backup: CloudBackup) -> String {
        if backup.isInClear { return "Not encrypted. Enter the passphrase on that iPad, or delete this." }
        let count = backup.documents == 1 ? "1 notebook" : "\(backup.documents) notebooks"
        return "\(count), \(backup.updated.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// A WebDAV server's address, name and password.
private struct WebDAVForm: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var isConnecting = false

    private var login: WebDAVStorage.Login? { WebDAVStorage.Login(address: address, user: user, password: password) }

    var body: some View {
        SettingsTrayGroup(footer: footer) {
            field { TextField("Address", text: $address, prompt: prompt("https://cloud.example.com/dav")).keyboardType(.URL).textContentType(.URL) }
            field { TextField("Name", text: $user, prompt: prompt("Name")).textContentType(.username) }
            field { SecureField("Password", text: $password, prompt: prompt("Password")).textContentType(.password) }
        }
        SettingsTrayGroup {
            SettingsButtonRow(title: "Connect", action: connect) { if isConnecting { ProgressView().controlSize(.small) } }
                .disabled(login == nil || user.isEmpty || isConnecting)
        }
    }

    private var footer: String? {
        if !address.isEmpty, login == nil { return "The address has to start with https://." }
        return workspace.cloud.faults[.webDAV].map {
            $0 == .signedOut ? "The server didn't accept the name and password." : CloudWords.fault($0, .webDAV)
        }
    }

    private func prompt(_ words: String) -> Text { Text(words).foregroundStyle(theme.faint.color) }

    private func field(@ViewBuilder _ field: () -> some View) -> some View { field().settingsField() }

    private func connect() {
        guard let login else { return }
        isConnecting = true
        Task {
            _ = await workspace.cloud.connect(login)
            isConnecting = false
        }
    }
}

extension View {
    /// A field a person types an address, a name or a password in, as a row.
    func settingsField() -> some View { modifier(SettingsField()) }
}

private struct SettingsField: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .font(Macaron.body(.body))
            .foregroundStyle(theme.text.color)
            .tint(theme.accent.color)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(minHeight: SettingsMetrics.row)
    }
}

/// Everything a passphrase is asked for: turning encryption on, which ends
/// on the recovery key, opening a folder another iPad encrypted, changing
/// the passphrase, and turning encryption off.
struct CloudKeySheet: View {
    enum Purpose: String, Identifiable {
        case encrypt, unlock, change, turnOff
        var id: Self { self }
    }

    let kind: CloudKind
    let purpose: Purpose

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var again = ""
    @State private var recovery: RecoveryKey?
    @State private var problem: String?
    @State private var isWorking = false
    @FocusState private var isFocused: Bool

    private var cloud: CloudSync { workspace.cloud }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                    if let recovery { saved(recovery) } else { asked }
                }
                .padding(SettingsMetrics.margin)
            }
            .background(theme.chrome.color)
            .navigationTitle(recovery == nil ? title : "Recovery key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if recovery == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if isWorking { ProgressView() } else { Button(action, action: go).disabled(!isReady) }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        .tint(theme.accent.color)
        .presentationSizing(.form)
        .presentationCornerRadius(MacaronRadius.sheet)
        // The recovery key is shown once, so a swipe does not lose it.
        .interactiveDismissDisabled(isWorking || recovery != nil)
        .onAppear { isFocused = purpose != .turnOff }
    }

    private var title: String {
        switch purpose {
        case .encrypt: "Turn on encryption"
        case .unlock: "Enter passphrase"
        case .change: "Change passphrase"
        case .turnOff: "Turn off encryption"
        }
    }

    private var action: String {
        switch purpose {
        case .encrypt: "Turn on"
        case .unlock: "Unlock"
        case .change: "Change"
        case .turnOff: "Turn off"
        }
    }

    private var isReady: Bool {
        switch purpose {
        case .encrypt, .change: typed.count >= LockedKey.shortestPassphrase && typed == again
        case .unlock: !typed.isEmpty
        case .turnOff: true
        }
    }

    @ViewBuilder private var asked: some View {
        if purpose == .turnOff {
            SettingsTrayGroup {
                SettingsRowFace(title: "\(kind.name) will be able to read the backup.", detail: "Recently deleted notebooks can't be restored afterward.") { EmptyView() }
            }
            if let problem { Text(problem).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color) }
        } else {
            SettingsTrayGroup(footer: problem ?? footer) {
                field(purpose == .unlock ? "Passphrase or recovery key" : "Passphrase", $typed)
                    .focused($isFocused)
                if purpose != .unlock { field("Passphrase again", $again) }
            }
        }
    }

    private var footer: String? {
        guard purpose != .unlock else { return nil }
        if !again.isEmpty, typed != again { return "The passphrases don't match." }
        return "Use at least \(LockedKey.shortestPassphrase) characters. Your other iPads will ask for it."
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        SecureField(name, text: text, prompt: Text(name).foregroundStyle(theme.faint.color))
            .font(Macaron.body(.body))
            .foregroundStyle(theme.text.color)
            .textContentType(purpose == .unlock ? .password : .newPassword)
            .accessibilityLabel(name)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onSubmit { if isReady { go() } }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(minHeight: SettingsMetrics.row)
    }

    private func saved(_ recovery: RecoveryKey) -> some View {
        // Four groups to a line, so it is copied down in two even halves.
        let groups = recovery.text.split(separator: "-")
        let lines = stride(from: 0, to: groups.count, by: 4).map { groups[$0..<min($0 + 4, groups.count)].joined(separator: "-") }
        return SettingsTrayGroup(footer: "It opens the backup if you forget the passphrase. Without either one, the backup can't be opened. This key isn't shown again.") {
            Text(lines.joined(separator: "\n"))
                // macaron: one-off a key to copy by hand, where every letter has to be told from the next
                .font(.system(.title3, design: .monospaced))
                .foregroundStyle(theme.text.color)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(SettingsMetrics.rowInset)
            ShareLink(item: recovery.text) {
                SettingsRowFace(title: "Save or share", symbol: .share) { EmptyView() }
            }
            .buttonStyle(SettingsRowStyle())
        }
    }

    private func go() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                switch purpose {
                case .encrypt: recovery = try await cloud.encrypt(kind, passphrase: typed)
                case .unlock:
                    try await cloud.unlock(kind, typed: typed)
                    dismiss()
                case .change:
                    try await cloud.changePassphrase(kind, to: typed)
                    dismiss()
                case .turnOff:
                    await cloud.stopEncrypting(kind)
                    dismiss()
                }
            } catch {
                problem = CloudWords.fault(error as? CloudFault ?? .refused("\(error)"), kind)
            }
        }
    }
}
