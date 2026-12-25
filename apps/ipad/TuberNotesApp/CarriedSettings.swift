import Foundation
import TNAssistant
import TNEditor
import TNLibrary
import TNModel
import TNSync

/// The preferences as a backup carries them, each under its own key as JSON.
/// The app's desk still holds every one: this reads what it holds, and hands
/// it what came in through the same ways in a tap goes through.
///
/// A sync shares how the app looks and draws. How the toolbars are laid out
/// and how Home is shown stay each iPad's own, since a 13-inch iPad and a
/// mini are not arranged alike; a restore brings those back too.
@MainActor
struct CarriedSettings: CloudSettings {
    weak var app: AppDesk?

    private struct One {
        let key: String
        let isShared: Bool
        /// Its JSON, in `last`'s bytes when it is still that value.
        let read: (Data?) -> Data?
        /// False when this build cannot read it.
        let take: (Data) -> Bool

        init<Value: Codable & Equatable>(_ key: String, shared: Bool = true, _ value: Value, _ take: @escaping (Value) -> Bool) {
            self.key = key
            isShared = shared
            read = { last in
                if let last, let held = try? JSONDecoder().decode(Value.self, from: last), held == value { return last }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                return try? encoder.encode(value)
            }
            self.take = { data in (try? JSONDecoder().decode(Value.self, from: data)).map(take) ?? false }
        }
    }

    private var all: [One] {
        guard let app else { return [] }
        func always<Value>(_ take: @escaping (Value) -> Void) -> (Value) -> Bool { { take($0); return true } }
        return [
            One("tn.toolPalette", app.palette.carried) { app.palette.adopt($0) },
            One("tn.colors", app.colors.record) { app.colors.adopt($0) },
            One("tn.pencil", app.pencil.carried, always { app.pencil.adopt($0) }),
            One("tn.theme", app.choice) { choice in
                // A theme this build has no row for is a later one's.
                if case .preset(let id) = choice, Theme.preset(id) == nil { return false }
                app.choose(choice)
                return true
            },
            One("tn.pages", PagesRecord(setting: app.pages), always { app.choosePages($0.setting) }),
            One("tn.scrolling", app.scrolling, always { app.chooseScrolling($0) }),
            One("tn.drawAndHold", app.drawAndHold, always { app.chooseDrawAndHold($0) }),
            One("tn.penGestures", app.penGestures, always { app.choosePenGestures($0) }),
            One("tn.lasso", app.lassoOptions, always { app.chooseLassoOptions($0) }),
            One("tn.fingerGestures", app.fingerGestures, always { app.chooseFingerGestures($0) }),
            One("tn.dateStamp", DateStampRecord(stamp: app.dateStamp), always { app.chooseDateStamp($0.stamp) }),
            One("tn.templates", app.recentTemplates, always { app.adopt($0) }),
            One("tn.export", app.boardExport, always { app.chooseBoardExport($0.style) }),
            One("tn.reading", app.reading, always { app.chooseReading($0) }),
            One("tn.recording", app.recordings.options, always { app.recordings.choose($0) }),
            One("tn.backgroundRemoval", app.backgroundRemovalOptions) { options in
                guard options.isValid else { return false }
                app.chooseBackgroundRemoval(options)
                return true
            },
            One("tn.assistant", app.askPreferences.record, always { app.askPreferences.adopt($0) }),
            One("tn.libraryView", shared: false, app.homeOptions.value, always { app.homeOptions.value = $0 }),
            One("tn.editorChrome", shared: false, app.savedEditorChrome, always { app.arrangeEditor($0) }),
            One("tn.editorArrangement", shared: false, app.savedArrangement) { arrangement in
                guard arrangement.isValid else { return false }
                app.adopt(arrangement)
                return true
            },
        ]
    }

    /// Every key a backup carries, for a test to hold to the app's.
    static func keys(of app: AppDesk) -> Set<String> { Set(CarriedSettings(app: app).all.map(\.key)) }

    private func values(shared: Bool, as last: [String: Data]) -> [String: Data] {
        all.filter { $0.isShared == shared }.reduce(into: [:]) { $0[$1.key] = $1.read(last[$1.key]) }
    }

    func shared(as last: [String: Data]) async -> [String: Data] { values(shared: true, as: last) }
    func own(as last: [String: Data]) async -> [String: Data] { values(shared: false, as: last) }

    @discardableResult
    func take(_ values: [String: Data]) async -> Set<String> {
        Set(all.filter { one in values[one.key].map(one.take) ?? false }.map(\.key))
    }
}
