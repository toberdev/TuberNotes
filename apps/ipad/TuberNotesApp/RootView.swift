import SwiftUI
import TNLibrary
import TNModel

/// The window: the library, the open notebooks over it, and the refusal
/// banner over both.
///
/// The library stays laid out under an open notebook, so going back finds
/// it where it was left, scrolled where it was, with the cover the notebook
/// came out of still in its place to land in. Nothing about the library
/// changes while a notebook covers it, not even whether it takes touches:
/// the notebook on top takes them, and VoiceOver is held to the notebook,
/// which is modal while it is open. A library told to change as the
/// notebook leaves redraws all of itself, and the first frames of the way
/// back are lost to it.
struct RootView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hero = NotebookHero()
    @State private var tabBubbleTrail = GlassBubbleTrail()

    var body: some View {
        // Read here, in the safe area, so it is the window's own: every view
        // below runs to the top edge, and the open notebook moves. The top is
        // the status bar's, and nothing when the bar is hidden. In a window
        // that isn't full screen it is as far as the buttons that close and
        // size it, which reach below the safe area and lay on Home.
        GeometryReader { window in
            content(safeArea: window.safeAreaInsets)
                .environment(\.windowSafeTop, max(
                    window.safeAreaInsets.top, window.containerCornerInsets.topLeading.height - MacaronGlass.rowTop
                ))
        }
    }

    private func content(safeArea: EdgeInsets) -> some View {
        ZStack {
            VStack(spacing: 0) {
                // The library has no top row, so the inspector arrangement
                // keeps the chip bar of what is open, flush with the top of
                // the display. The tabs arrangement lists the open
                // notebooks in its dock, and the sidebar lists places only
                // (`LibrarySidebarArrangement`), so the bar stands down for
                // both.
                if LibraryView.presentation(of: workspace.browser) == .inspector {
                    TabBar()
                }
                LibraryView()
            }
            // The whole window, whatever the library keeps clear of, with
            // the window's insets handed down to the editor. The keyboard's
            // region too: the keyboard never resizes the editor
            // (`Docs/Design/Feel.md`, *The page and the chrome*). Its insets
            // are read where the keyboard is ignored: the window's own
            // reach to the foot of the keyboard when it is up, and handed
            // down, the editor's chrome took the keyboard as an inset and
            // the page re-fitted above it whenever anything was typed.
            GeometryReader { calm in
                EditorStage(safeArea: EdgeInsets(
                    top: safeArea.top,
                    leading: calm.safeAreaInsets.leading,
                    bottom: calm.safeAreaInsets.bottom,
                    trailing: calm.safeAreaInsets.trailing
                ))
                .environment(\.glassBubbleTrail, tabBubbleTrail)
                .ignoresSafeArea([.container, .keyboard])
            }
            .ignoresSafeArea(.keyboard)
        }
        .coordinateSpace(.named(NotebookHero.space))
        .environment(hero)
        .ignoresSafeArea(edges: .top)
        // An open notebook is modal, to keep VoiceOver out of the library under
        // it, and what stands over both at the foot is not to go with it.
        .accessibilityElement(children: .contain)
        .overlay(alignment: .bottom) {
            VStack(spacing: Spacing.m) {
                RecordingCapsule()
                PresentCapsule()
            }
            .padding(.bottom, Spacing.l + footToolbar)
        }
        .ignoresSafeArea(.keyboard)
        .takesTabs(workspace)
        .renamesTabs(workspace)
        // What the app has to say, at the foot: along the top it lay over
        // Home, the tabs and Undo for as long as it was up, and a backup's
        // import takes minutes. Over the keyboard, where there is one.
        .overlay(alignment: .bottom) {
            VStack(spacing: Spacing.s) {
                if let tab = workspace.activeTab, workspace.cloud.waiting.contains(tab.id), workspace.library.locks.isOpen(tab.id) {
                    ChangedElsewhere { await workspace.update(tabID: tab.id) }
                        .transition(.arrive(from: .bottom, reduced: reduceMotion))
                }
                banner
                if let notice = workspace.notice {
                    HomeNoticeCapsule(notice: notice)
                        .transition(.arrive(from: .bottom, reduced: reduceMotion))
                }
                // Off an open page, which it would lie over all that while.
                if let importing = workspace.importing, !importing.isHeldBack, importing.isOfOne || workspace.activeTab == nil {
                    ImportProgress(importing: importing) { workspace.stopImporting() }
                        .transition(.arrive(from: .bottom, reduced: reduceMotion))
                }
                if let exported = workspace.exported, workspace.activeTab == nil {
                    ExportReady(exported: exported) { workspace.closeExported() }
                        .transition(.arrive(from: .bottom, reduced: reduceMotion))
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal)
            .padding(.bottom, Spacing.l + footToolbar + (hasRecordingCapsule ? GlassMetrics.editor.capsule + Spacing.m : 0) + (PresentCapsule.isUp(in: workspace) ? GlassMetrics.editor.capsule + Spacing.m : 0))
        }
        .background { if workspace.present.holder === workspace { OtherScreenAsk(isOn: workspace.present.options.mode != .everything) } }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: PresentCapsule.isUp(in: workspace))
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.recordings.recorder.session?.id)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.recordings.player.item?.recording.id)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.activeTab?.editor.showsZoomWindow)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.activeTab?.editor.footCover)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.cloud.waiting)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.importing?.isHeldBack ?? true)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.exported == nil)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.banner)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.notice)
        // The app declares its own file, a GoodNotes notebook, a zip, which
        // GoodNotes' backup is, a font, a PDF, a PowerPoint deck and a Word
        // document (`project.yml`). A widget's tap comes in here too.
        .onOpenURL { workspace.open(address: $0) }
        .onContinueUserActivity(SystemSpotlight.activity) { activity in
            guard let place = SystemSpotlight.place(in: activity) else { return }
            Task { await workspace.open(found: place) }
        }
        // Settings belongs to the window rather than to the library, so it
        // comes up over an open notebook as readily as over the library. It
        // is presented by UIKit apart from this view, so it is handed what
        // it reads.
        .settingsPresentation(isPresented: Bindable(workspace).isSettingsShown) {
            SettingsPanel()
                .environment(workspace)
                .preferredColorScheme(presetScheme)
        }
        .lockWindow(of: workspace, isHere: !workspace.isSettingsShown)
        // Asked for from Home and from an open notebook.
        .sheet(item: Bindable(workspace).boardRequest) { request in
            ToBoardSheet(request: request) { workspace.makeWhiteboard(from: request, laidOut: $0) }
                .environment(\.macaron, workspace.theme)
        }
        .sheet(item: Bindable(workspace).cardsRequest) { request in
            WrittenCardsSheet(request: request)
                .environment(workspace)
                .environment(\.macaron, workspace.theme)
        }
        #if DEBUG
        .overlay { if let shot = LaunchScene.current.widgets, LaunchScene.current.sheet == nil { WidgetGallery(shot: shot) } }
        .overlay { if let shot = LaunchScene.current.siri { SiriGallery(shot: shot) } }
        #endif
        .environment(\.macaron, workspace.theme)
        .background(workspace.theme.ground.color)
        // What UIKit draws itself (alerts, menus, the keyboard) follows a
        // preset rather than the hour. System leaves the hour alone, so
        // the scheme read below is still the system's own.
        #if DEBUG
        .overlay(alignment: .trailing) { if LaunchScene.current.present == .screen { SecondScreenShot() } }
        #endif
        .preferredColorScheme(presetScheme)
        // The view reports the hour and the app's desk decides what to do
        // with it: a theme picked by hand is a choice, and the system does
        // not get to overrule it.
        .onAppear { workspace.sees(scheme) }
        .onChange(of: scheme) { _, scheme in workspace.sees(scheme) }
    }

    @ViewBuilder private var banner: some View {
        if let message = workspace.banner {
            MacaronBanner(message: message, onDismiss: { workspace.dismissBanner() }) {
                if let tabID = workspace.discardableTabID {
                    // The one thing that still works when a save will not.
                    MacaronButton(title: "Discard and close", fill: workspace.theme.accent) {
                        Task { await workspace.discardAndClose(tabID: tabID) }
                    }
                } else if message == workspace.differencesBanner {
                    LibraryActionButton(title: "Show", isPrimary: false) { workspace.showImportDifferences() }
                }
            }
                .transition(.arrive(from: .bottom, reduced: reduceMotion))
        }
    }

    private var hasRecordingCapsule: Bool {
        let recordings = workspace.recordings
        return recordings.recorder.session != nil || recordings.player.item.map { !workspace.showsRecordings(of: $0.document) } == true
    }

    /// What stands along the foot already, which the recording's capsule and
    /// what the app has to say stand over: Home's dock, or the bar under what
    /// is being chosen there; in a notebook the zoom window, a toolbar, a panel
    /// or a card, and the sign that it is open to read only.
    private var footToolbar: CGFloat {
        guard let tab = workspace.activeTab else {
            return LibraryOpenDock.isUp(in: workspace) || workspace.browser.isSelecting ? GlassMetrics.editor.capsule + Spacing.m : 0
        }
        // Nothing of it is there while it is locked.
        guard workspace.library.locks.isOpen(tab.id) else { return 0 }
        let editor = tab.editor
        let line = GlassMetrics.editor.capsule + MacaronGlass.rowGap, isReading = editor.isReading && !workspace.isArrangingChrome
        // Reading, the toolbar is there only for what is left on it.
        let layout = workspace.editorChrome.layout
        let isEmpty = isReading && workspace.arrangement[layout].over(editor).items(in: layout == .classic ? .style : .toolbar).isEmpty
        return (workspace.toolbarSlot == .bottom && !isEmpty ? line : 0) + (isReading ? line : 0) + editor.zoomWindowLift + editor.footCover
            + (workspace.present.isPresenting(tab.id) ? workspace.present.footLine : 0)
    }

    /// A preset's own light or dark, and nothing when following the system.
    private var presetScheme: ColorScheme? {
        workspace.choice == .system ? nil : (workspace.theme.invertsMix ? .dark : .light)
    }
}

/// A notebook on its way in from a file, or the library on its way out to
/// one: what it is, how far it has got, and a way to stop.
private struct ImportProgress: View {
    let importing: Workspace.Importing
    let onStop: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Macaron.columnGap) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(importing.title)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                ProgressView(value: importing.done)
                    .tint(theme.accent.color)
                if let place = importing.place {
                    Text(place)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                        .monospacedDigit()
                }
            }
            Keycap(importing.stop, icon: .close, symbolSize: .footnote, fill: theme.chrome, style: .ghost, size: 44, action: onStop)
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Macaron.shellPadding)
        .padding(.vertical, Macaron.shellPadding)
        .macaronSurface(radius: MacaronRadius.around(MacaronRadius.control, by: Macaron.shellPadding), elevation: .floating)
        .frame(maxWidth: 420)
    }
}

/// The library in a file, made and waiting: how big it is, what isn't in it,
/// the share sheet, and the way to be done with it.
private struct ExportReady: View {
    let exported: Workspace.Exported
    let onClose: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Macaron.columnGap) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(Workspace.title(of: exported.made))
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                Text([Int64(exported.byteCount).formatted(.byteCount(style: .file)), Workspace.note(on: exported.made)].compactMap(\.self).joined(separator: ". "))
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ShareLink(item: exported.url) { Text("Share") }
                .buttonStyle(SharePress())
            Keycap("Done", icon: .close, symbolSize: .footnote, fill: theme.chrome, style: .ghost, size: 44, action: onClose)
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Macaron.shellPadding)
        .padding(.vertical, Macaron.shellPadding)
        .macaronSurface(radius: MacaronRadius.around(MacaronRadius.control, by: Macaron.shellPadding), elevation: .floating)
    }
}

/// The system's share button with the app's main cap for its face.
private struct SharePress: ButtonStyle {
    @Environment(\.macaron) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Macaron.title(.subheadline))
            .padding(.horizontal, Spacing.l)
            .frame(height: 44)
            .modifier(KeycapFace(fill: theme.accent, radius: MacaronRadius.control))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(.rect)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}

/// The open notebook was changed on another iPad: the way to take it in,
/// which closes and opens it, so it waits to be asked.
private struct ChangedElsewhere: View {
    let onUpdate: () async -> Void

    @Environment(\.macaron) private var theme
    @State private var isUpdating = false

    var body: some View {
        HStack(spacing: Macaron.columnGap) {
            Text("Changed on another iPad")
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
            MacaronButton(title: "Update", fill: theme.accent) {
                isUpdating = true
                Task {
                    await onUpdate()
                    isUpdating = false
                }
            }
            .disabled(isUpdating)
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Macaron.shellPadding)
        .padding(.vertical, Macaron.shellPadding)
        .macaronSurface(radius: MacaronRadius.around(MacaronRadius.control, by: Macaron.shellPadding), elevation: .floating)
    }
}

private struct TabBar: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.windowSafeTop) private var windowSafeTop

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Macaron.columnGap) {
                libraryChip
                if !workspace.tabsAtHome.isEmpty {
                    MacaronTrack {
                        ForEach(workspace.tabsAtHome) { tab in
                            GlassFileTab(
                                title: tab.name, isChosen: tab.id == workspace.activeTabID,
                                onClose: { Task { await workspace.close(tabID: tab.id) } }
                            ) { workspace.activeTabID = tab.id }
                                .fixedSize()
                                .tabHold(tab, isOnChrome: false)
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.s)
            .frame(height: 52)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity)
        .tabRow()
        // Below the system's strip, where a tap is taken for the swipe that
        // brings the menu bar down; the chrome behind runs to the top.
        .padding(.top, MacaronGlass.top(belowSafeArea: windowSafeTop))
        .background {
            theme.chrome.color
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.hairline).frame(height: Macaron.line)
                }
        }
    }

    /// Home, held: this bar is only on screen while Home is, so the chip
    /// says where you are.
    private var libraryChip: some View {
        Button {
            workspace.showLibrary()
        } label: {
            FlatChip(isHeld: true, width: nil) {
                HStack(spacing: Macaron.rowGap) {
                    IconView(.home).font(Macaron.title(.subheadline))
                    Text("Home").font(Macaron.title(.subheadline))
                }
                .padding(.horizontal, Spacing.s)
            }
        }
        .buttonStyle(.plain)
    }
}
