import SwiftUI
import TNAssistant
import TNLibrary
import TNModel

/// Memory in Settings: whether Ask remembers, and the way to what it does.
struct AskMemoryGroup: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let preferences = workspace.askPreferences
        SettingsTrayGroup(title: "Memory") {
            SettingsToggleRow(title: "Remember across chats", isOn: Binding(get: { preferences.remembers }, set: { preferences.remembers = $0 }))
            SettingsLinkRow(title: "Memories", value: "\(workspace.ask.memory.memories.count)", route: .memories)
        }
    }
}

/// What Ask may do on the person's pages, and the notebooks it leaves alone.
struct AskPermissionsGroup: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let preferences = workspace.askPreferences
        SettingsTrayGroup(title: "What Ask can do") {
            ForEach(AskAbility.allCases, id: \.self) { ability in
                SettingsMenuRow(title: ability.title, value: preferences.permission(ability).title) {
                    Picker(ability.title, selection: Binding(get: { preferences.permission(ability) }, set: { preferences.set(ability, to: $0) })) {
                        ForEach(AskPermission.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
            }
            ForEach(HostedTool.allCases, id: \.self) { tool in
                SettingsToggleRow(
                    title: tool.title, isOn: Binding(get: { preferences.hosted.contains(tool) }, set: { preferences.allow(tool, $0) })
                )
                if tool == .web, preferences.hosted.contains(.web) {
                    SettingsToggleRow(title: "Free search with Exa", isOn: Binding(get: { preferences.usesExa }, set: { preferences.usesExa = $0 }))
                }
            }
            SettingsMenuRow(title: "Look through", value: preferences.reach.name) {
                Picker("Look through", selection: Binding(get: { preferences.reach }, set: { preferences.reach = $0 })) {
                    ForEach(AskReach.allCases.reversed(), id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
            }
            SettingsLinkRow(title: "Kept out", value: preferences.record.keptOut.isEmpty ? "None" : "\(preferences.record.keptOut.count)", route: .keptOut)
        }
    }
}

extension AskAbility {
    var title: String {
        switch self {
        case .notes: "Notes beside your work"
        case .text: "Text on a page"
        case .pages: "New pages"
        }
    }
}

extension HostedTool {
    var title: String {
        switch self {
        case .web: "Search the web"
        case .code: "Run code"
        }
    }
}

extension AskPermission {
    var title: String {
        switch self {
        case .always: "Always"
        case .ask: "Ask first"
        case .off: "Off"
        }
    }
}

/// Everything remembered, by what it is about: a tap to change the words of
/// one, and a way to forget one or all of them.
struct AskMemoriesPage: View {
    @Environment(Workspace.self) private var workspace
    @State private var edited: Memory?
    @State private var words = ""
    @State private var refusal: String?
    @State private var isForgettingAll = false

    var body: some View {
        let book = workspace.ask.memory
        SettingsPageBody(title: "Memories") {
            if book.memories.isEmpty {
                SettingsTrayGroup {
                    SettingsRowFace(title: "Nothing remembered yet", isMuted: true) { EmptyView() }
                }
            }
            ForEach(Memory.Topic.allCases, id: \.self) { topic in
                let kept = book.memories.filter { $0.topic == topic }
                if !kept.isEmpty {
                    SettingsTrayGroup(title: topic.name) {
                        ForEach(kept) { memory in
                            SettingsButtonRow(title: memory.text, detail: memory.until.map { "Until \($0.formatted(.dateTime.month(.wide).day().year()))" }) {
                                words = memory.text
                                refusal = nil
                                edited = memory
                            } accessory: {
                                SettingsChevron()
                            }
                            .contextMenu {
                                Button("Forget", icon: .trash, role: .destructive) { book.forget(memory.id) }
                            }
                        }
                    }
                }
            }
            if !book.memories.isEmpty {
                SettingsTrayGroup {
                    SettingsButtonRow(title: "Forget everything", role: .destructive) { isForgettingAll = true } accessory: { EmptyView() }
                }
            }
        }
        .alert("Memory", isPresented: Binding(get: { edited != nil }, set: { if !$0 { edited = nil } }), presenting: edited) { memory in
            TextField("Memory", text: $words, axis: .vertical)
            Button("Save") {
                if case .failure(let refused) = book.change(memory.id, to: words) { refusal = refused.reason }
            }
            Button("Forget", role: .destructive) { book.forget(memory.id) }
            Button("Cancel", role: .cancel) {}
        }
        .alert(refusal ?? "", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK") {}
        }
        .confirmationDialog("Forget everything Ask remembers?", isPresented: $isForgettingAll, titleVisibility: .visible) {
            Button("Forget everything", role: .destructive) { book.forgetAll() }
        }
    }
}

/// The notebooks Ask never looks through, chosen from all of them.
struct AskKeptOutPage: View {
    @Environment(Workspace.self) private var workspace
    @State private var notebooks: [LibraryReader.Entry]?

    var body: some View {
        let preferences = workspace.askPreferences
        SettingsPageBody(title: "Kept out") {
            if let notebooks {
                SettingsTrayGroup {
                    if notebooks.isEmpty {
                        SettingsRowFace(title: "No notebooks", isMuted: true) { EmptyView() }
                    }
                    ForEach(notebooks, id: \.id) { notebook in
                        SettingsChoiceRow(
                            title: notebook.name, detail: notebook.folder.isEmpty ? nil : notebook.folder,
                            isChosen: preferences.isKeptOut(notebook.id)
                        ) {
                            preferences.keepOut(notebook.id, !preferences.isKeptOut(notebook.id))
                        }
                    }
                }
            }
        }
        .task { notebooks = await workspace.ask.reader.notebooks().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }
}
