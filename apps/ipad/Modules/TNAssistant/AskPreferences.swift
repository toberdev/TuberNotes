import Foundation
import Observation
import TNModel

/// Where the pane sits when it is open.
package enum AskPlacement: String, Codable, Sendable, CaseIterable {
    /// Flush to the trailing edge, the page narrowed beside it.
    case docked
    /// A card on glass over the page, moving nothing.
    case floating
}

/// How far the assistant may look for itself, past what a question carries.
package enum AskReach: String, Codable, Sendable, CaseIterable {
    /// What is attached, and nothing else.
    case attached
    /// Every page of the notebook that is open.
    case notebook
    /// Every notebook, but those kept out.
    case library
}

/// The kinds of thing the assistant can do that the person has a say in.
package enum AskAbility: String, Codable, Sendable, CaseIterable, CodingKeyRepresentable {
    /// Notes beside the ink, on their own layer.
    case notes
    /// Text on a page.
    case text
    /// New pages.
    case pages
}

/// Whether it does it, asks first, or doesn't.
package enum AskPermission: String, Codable, Sendable, CaseIterable {
    case always, ask, off
}

/// How long a chat may get before it is compacted by itself, in tokens the
/// person picked, or never. Not picked, it is Auto.
package enum AskCompaction: String, Codable, Sendable, CaseIterable {
    case at100K, at200K, at400K, at600K, never

    private var tokens: Int? {
        switch self {
        case .at100K: 100_000
        case .at200K: 200_000
        case .at400K: 400_000
        case .at600K: 600_000
        case .never: nil
        }
    }

    /// The size a chat is compacted at in a window of `window`: Auto leaves
    /// a fifth of it for the question that fills the rest and its answer.
    package static func limit(_ picked: AskCompaction?, window: Int) -> Int? {
        guard let picked else { return window / 5 * 4 }
        return picked.tokens
    }
}

/// The assistant's preference: what it is asked with, where the pane sits,
/// how far it looks and what it may do, one record under `tn.assistant`
/// (`Docs/Contract.md`, *A preference is one value under one key*). A model
/// this build does not offer does not decode, so the record is unreadable
/// and the built-in stands.
package struct AskPreferencesRecord: Codable, Sendable, Equatable {
    package var model: AskModel
    package var effort: AskEffort
    package var placement: AskPlacement
    package var reach: AskReach
    /// Notebooks the assistant never reads unless a page of one is attached.
    package var keptOut: Set<NotebookID>
    /// Whether it keeps what it learns about the person, and is told it.
    package var remembers: Bool
    /// What the person has said about each ability. One they have said
    /// nothing about has its own start (`AskPreferences.permission`).
    package var permissions: [AskAbility: AskPermission]
    /// Nil is Auto, written as no key.
    package var compaction: AskCompaction?
    /// The provider's own tools the person turned off. Nil is none, written
    /// as no key.
    package var hostedOff: Set<HostedTool>?
    /// Exa's free search turned off. Nil is on, written as no key.
    package var exaOff: Bool?

    package init(
        model: AskModel, effort: AskEffort = .medium, placement: AskPlacement, reach: AskReach = .library,
        keptOut: Set<NotebookID> = [], remembers: Bool = true, permissions: [AskAbility: AskPermission] = [:],
        compaction: AskCompaction? = nil
    ) {
        self.compaction = compaction
        self.model = model
        self.effort = effort
        self.placement = placement
        self.reach = reach
        self.keptOut = keptOut
        self.remembers = remembers
        self.permissions = permissions
    }

    /// Opus at medium, docked, with the whole library to look in.
    package static let builtIn = AskPreferencesRecord(model: .claudeOpus, placement: .docked)
}

package protocol AskPreferencesStore: Sendable {
    func load() -> AskPreferencesRecord?
    func save(_ record: AskPreferencesRecord)
}

/// The owner of the record: it holds it and writes it whole when it
/// changes, once per change.
@MainActor @Observable
package final class AskPreferences {
    package private(set) var record: AskPreferencesRecord
    @ObservationIgnored private let store: any AskPreferencesStore

    package init(store: any AskPreferencesStore) {
        self.store = store
        record = store.load() ?? .builtIn
    }

    /// The effort stays what was chosen, as far as the model goes.
    package var model: AskModel {
        get { record.model }
        set { change { $0.model = newValue; $0.effort = newValue.effort(upTo: $0.effort) } }
    }

    package var effort: AskEffort {
        get { record.effort }
        set { change { $0.effort = $0.model.effort(upTo: newValue) } }
    }

    package var placement: AskPlacement {
        get { record.placement }
        set { change { $0.placement = newValue } }
    }

    package var reach: AskReach {
        get { record.reach }
        set { change { $0.reach = newValue } }
    }

    package var remembers: Bool {
        get { record.remembers }
        set { change { $0.remembers = newValue } }
    }

    package var compaction: AskCompaction? {
        get { record.compaction }
        set { change { $0.compaction = newValue } }
    }

    package var hosted: Set<HostedTool> { Set(HostedTool.allCases).subtracting(record.hostedOff ?? []) }

    package var usesExa: Bool {
        get { record.exaOff != true }
        set { change { $0.exaOff = newValue ? nil : true } }
    }

    package func allow(_ tool: HostedTool, _ isOn: Bool) {
        change {
            var off = $0.hostedOff ?? []
            if isOn { off.remove(tool) } else { off.insert(tool) }
            $0.hostedOff = off.isEmpty ? nil : off
        }
    }

    /// The whole record, as another iPad has it or a backup did.
    package func adopt(_ other: AskPreferencesRecord) { change { $0 = other } }

    package func isKeptOut(_ notebook: NotebookID) -> Bool { record.keptOut.contains(notebook) }

    package func keepOut(_ notebook: NotebookID, _ isOut: Bool) {
        change { if isOut { $0.keptOut.insert(notebook) } else { $0.keptOut.remove(notebook) } }
    }

    /// Notes land on a layer of their own that one tap clears, so they need
    /// no asking; what changes the person's pages asks first.
    package func permission(_ ability: AskAbility) -> AskPermission {
        record.permissions[ability] ?? (ability == .notes ? .always : .ask)
    }

    package func set(_ ability: AskAbility, to permission: AskPermission) {
        change { $0.permissions[ability] = permission }
    }

    private func change(_ edit: (inout AskPreferencesRecord) -> Void) {
        var next = record
        edit(&next)
        guard next != record else { return }
        record = next
        store.save(next)
    }
}
