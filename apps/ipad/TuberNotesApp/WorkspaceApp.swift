import SwiftUI
import TNAssistant
import TNEditor
import TNLibrary
import TNModel
import TNNotebook

/// What is the app's, by the names a window's views and its own work have for
/// it. Every one is `AppDesk`'s, and to change one is to ask that.
extension Workspace {
    var library: Library { app.library }
    var reader: LibraryReader { app.reader }
    var readingAhead: ReadAhead { app.readingAhead }
    var identitiesReady: Bool { app.identitiesReady }

    var choice: ThemeChoice { app.choice }
    var theme: Theme { app.theme }
    var pages: PagesSetting { app.pages }
    var scrolling: PageScrolling { app.scrolling }
    var reading: ReadingOptions { app.reading }
    var editorChrome: EditorChromeOptions { app.editorChrome }
    var savedEditorChrome: EditorChromeOptions { app.savedEditorChrome }
    var arrangement: EditorArrangement { app.arrangement }
    var savedArrangement: EditorArrangement { app.savedArrangement }

    var palette: ToolPalette { app.palette }
    var colors: ColorBook { app.colors }
    var pencil: PencilBindings { app.pencil }
    var drawAndHold: DrawAndHold { app.drawAndHold }
    var penGestures: PenGestures { app.penGestures }
    var lassoOptions: LassoOptions { app.lassoOptions }
    var fingerGestures: FingerGestures { app.fingerGestures }
    var dateStamp: DateStamp { app.dateStamp }
    var boardExport: BoardExportRecord { app.boardExport }
    var backgroundRemovalOptions: BackgroundRemovalOptions { app.backgroundRemovalOptions }
    var fonts: FontShelf { app.fonts }
    var elements: ElementShelf { app.elements }
    var templates: TemplateShelf { app.templates }
    var recentTemplates: RecentTemplates { app.recentTemplates }

    var ask: AskServices { app.ask }
    var askPreferences: AskPreferences { app.askPreferences }
    var access: AssistantAccess { app.access }
    var canWriteCards: Bool { app.canWriteCards }

    var tags: TagShelf { app.tags }
    var tagsBehindLocks: Set<String> { app.tagsBehindLocks }
    var tasks: HomeTasks { app.tasks }
    var cards: CardDesk { app.cards }
    var reminder: StudyReminder { app.reminder }
    var calendars: CalendarDesk { app.calendars }

    var recordings: RecordingDesk { app.recordings }
    var present: PresentDesk { app.present }
    var cloud: CloudSync { app.cloud }
    var lockDesk: LockDesk { app.lockDesk }
    var widgets: WidgetDesk { app.widgets }
    var spotlight: SpotlightDesk { app.spotlight }

    func refreshIdentities() async { await app.refreshIdentities() }
    func whenReady() async -> Bool { await app.whenReady() }
}
