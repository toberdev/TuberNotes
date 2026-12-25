import AppIntents

/// What Siri, Spotlight and the Shortcuts app offer without anything being set
/// up. The pictures are the system's, which is all it takes here.
struct TuberNotesShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.navy

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickNote(),
            phrases: ["Quick note in \(.applicationName)", "Start a quick note in \(.applicationName)", "Write a note in \(.applicationName)"],
            shortTitle: "Quick note", systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: OpenNotebook(),
            phrases: ["Open \(\.$target) in \(.applicationName)", "Open a notebook in \(.applicationName)", "Show \(\.$target) in \(.applicationName)"],
            shortTitle: "Open notebook", systemImageName: "book"
        )
        AppShortcut(
            intent: NewNotebook(),
            phrases: [
                "Start a note in \(\.$folder) in \(.applicationName)", "New notebook in \(\.$folder) in \(.applicationName)",
                "Start a note in \(.applicationName)", "New notebook in \(.applicationName)",
            ],
            shortTitle: "New notebook", systemImageName: "plus.rectangle.portrait"
        )
        AppShortcut(
            intent: WhatDidIWrite(),
            phrases: ["What did I write in \(.applicationName)", "What did I write about in \(.applicationName)", "Search my \(.applicationName) notes"],
            shortTitle: "What did I write about", systemImageName: "text.magnifyingglass"
        )
        AppShortcut(
            intent: AddPage(),
            phrases: ["Add a page in \(.applicationName)", "Add a \(\.$paper) page in \(.applicationName)", "New page in \(.applicationName)"],
            shortTitle: "Add page", systemImageName: "doc.badge.plus"
        )
        AppShortcut(
            intent: StampDate(),
            phrases: ["Stamp the date in \(.applicationName)", "Date this page in \(.applicationName)"],
            shortTitle: "Stamp the date", systemImageName: "calendar"
        )
        AppShortcut(
            intent: StartRecording(),
            phrases: ["Start recording in \(.applicationName)", "Record in \(\.$notebook) in \(.applicationName)", "Record in \(.applicationName)"],
            shortTitle: "Start recording", systemImageName: "mic"
        )
    }
}
