import PhotosUI
import SwiftUI
import TNAssistant
import TNEditor
import TNFormat
import TNLibrary
import TNModel
import TNNotebook
import UIKit
import UniformTypeIdentifiers
import VisionKit

/// One open notebook: the canvas to every edge, the floating chrome over
/// it, and the save refusal under the top row. Nothing here reads the
/// notebook; the view model is the only thing that does.
struct EditorView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.windowSafeTop) private var windowSafeTop
    /// False while the notebook is still in its cover, opening or closing.
    @Environment(\.isEditorChromeShown) private var isChromeShown
    @Environment(\.scenePhase) private var scenePhase
    /// The window's safe area at the sides and the bottom, measured where
    /// the notebook is not moving; the top is `windowSafeTop`'s.
    @Environment(\.editorSafeArea) private var safeArea
    let editor: EditorViewModel

    /// The tool settings being shown, off the cap that asked for them.
    @State private var toolSettings: ToolSettingsRequest?
    /// Where the chrome's foot is, as it last reported it: the banners hang
    /// from it.
    @State private var chromeFoot = MacaronGlass.rowBottom
    /// The same foot without the toolbar's own line under the row, which is
    /// the toolbar's and not the room's.
    @State private var roomFoot = MacaronGlass.rowBottom

    @State private var isPickingPhoto = false
    @State private var isTakingPhoto = false
    @State private var isScanning = false
    @State private var photoDestination = PhotoDestination.layerOnCurrentPage
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isPickingPDF = false
    @State private var isPickingLinkTarget = false
    /// The template picker, to add a page.
    @State private var isAddingPage = false
    /// What Add page's panel asked for, until that has made its pages or
    /// been put away. Nil while a picker is up for Insert.
    @State private var newPageRequest: NewPageRequest?
    @State private var isChangingPaper = false
    @State private var isPaperPhotoPending = false

    /// What the picked photos are for. The picker serves three destinations,
    /// and a Bool for each beside `isPickingPhoto` could claim two at once.
    private enum PhotoDestination {
        case layerOnCurrentPage
        case paperForCurrentPage
        case newPage(EditorViewModel.NewPagePlace)

        /// How many can be picked at once. A page has one paper.
        var most: Int { if case .paperForCurrentPage = self { 1 } else { 20 } }
    }
    /// The pages sidebar widened into every page at once, over the page.
    /// Narrow again whenever it next opens.
    @State private var isPagesWide = false
    /// The canvas's own size, which the chrome's insets must leave room in.
    @State private var canvasSize = CGSize.zero
    /// The page, as a place a tab of another window is held over.
    @State private var tabPlace = UUID()
    /// The page being saved as a template.
    @State private var templateDraft: TemplateDraft?
    /// The panel of things to put on the page is up.
    @State private var openPanel: BesidePanel?
    /// Which part of it, from when it is first up, and what is searched for.
    @State private var elementsTab: ElementsPanel.Tab?
    @State private var elementsQuery: String?
    /// How tall that is under the page.
    @State private var elementsHeight = ElementsPanel.Place.height
    /// How tall one of the others is there.
    @State private var listHeight: CGFloat = 260
    /// How tall a shape's card is.
    @State private var cardHeight: CGFloat = 0
    /// How tall Find's panel is.
    @State private var findHeight: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSceneCaptured) private var isCaptured

    var body: some View {
        // The Ask pane docks beside the page or floats over it; its stage
        // says how wide the docked pane is, the moment it starts to dock or
        // to leave, and the chrome and the page make way on its spring.
        AskStage(editor: editor, chromeBottom: chromeTop + chromeFoot, chromeSides: chromeSides) { dock in
            page(dock: dock)
        }
        .macaronDenseText()
        .allowsHitTesting(!editor.isPhotoLifted)
        .accessibilityHidden(editor.isPhotoLifted)
        // Table asked for from the menu bar, with Insert put off the bars.
        .overlay(alignment: .top) {
            if !hasInsert { Color.clear.frame(width: 1, height: 1).tablePicker(for: editor).padding(.top, chromeTop + chromeFoot) }
        }
        .overlay {
            if let request = editor.imageBackgroundRequest {
                ImageBackgroundPreview(editor: editor, request: request, defaults: workspace.backgroundRemovalOptions)
                    .id(request.id)
            } else if let request = editor.cropRequest {
                PhotoCropView(editor: editor, request: request)
                    .id(request.id)
            }
        }
    }

    /// What the chrome holds at the sides and the foot, for the floating Ask
    /// pane to settle clear of: a parked toolbar, and the pages sidebar
    /// at the edge while it is out. A floating pane has the whole width: no
    /// docked one is beside it.
    private var chromeSides: EdgeInsets {
        let pages = workspace.isPagesOpen ? sidebarWidth(dock: 0) : 0
        return EdgeInsets(
            top: 0,
            leading: sideToolbar(.leading, dock: 0) + pages,
            bottom: sideToolbar(.bottom, dock: 0),
            trailing: sideToolbar(.trailing, dock: 0)
        )
    }

    /// A lasso selection's Ask, up until it is put or the popover goes.
    private var selectionAsk: Binding<EditorViewModel.SelectionAsk?> {
        Binding(get: { editor.selectionAsk }, set: { if $0 == nil { editor.dismissSelectionAsk() } })
    }

    /// A selection's Color, up until it is put away.
    private var isColoringSelection: Binding<Bool> {
        Binding(get: { editor.selectionColoring != nil }, set: { if !$0 { editor.dismissSelectionColoring() } })
    }

    /// What a held link says, and the address asked for some words, each up
    /// until it is put away.
    private var isShowingLink: Binding<Bool> {
        Binding(get: { editor.linkCard != nil }, set: { if !$0 { editor.dismissLinkCard() } })
    }

    private var isChangingSideTab: Binding<Bool> {
        Binding(get: { editor.sideTabCard != nil }, set: { if !$0 { editor.dismissSideTabCard() } })
    }

    private var isShowingTag: Binding<Bool> {
        Binding(get: { editor.tagCard != nil }, set: { if !$0 { editor.dismissTagCard() } })
    }

    private var isDatingTasks: Binding<Bool> {
        Binding(get: { editor.taskDating != nil }, set: { if !$0 { editor.dismissTaskDating() } })
    }

    private var isAddressingLink: Binding<Bool> {
        Binding(get: { editor.linkAddressing != nil }, set: { if !$0 { editor.dismissLinkAddressing() } })
    }

    /// The thickness of the pen, off the zoom window's bar.
    private var isSettingZoomWidths: Binding<Bool> {
        Binding(get: { editor.zoomWindowWidths != nil }, set: { if !$0 { editor.dismissZoomWindowWidths() } })
    }

    /// More fonts, from either font menu, up until it is put away.
    private var isAskingForFonts: Binding<Bool> {
        Binding(get: { editor.fontsAsk != nil }, set: { if !$0 { editor.putFontsAway() } })
    }

    /// The export sheet, up from Share until it is put away.
    private var tabName: String { workspace.tabs.first { $0.id == editor.notebookID }?.name ?? "" }

    private var exportDraft: Binding<EditorViewModel.ExportDraft?> {
        Binding(get: { editor.exportDraft }, set: { if $0 == nil { editor.closeExport() } })
    }

    /// The canvas, the chrome over it, and everything it presents.
    ///
    /// `dock` is how wide the docked Ask pane is at the trailing edge, or 0.
    /// The canvas keeps the whole width under it and is told the pane as an
    /// inset; the chrome, the banners and the sidebar are laid out in the
    /// room beside it. Both change in the pane's animation.
    private func page(dock: CGFloat) -> some View {
        // The page runs to every edge and the chrome floats over it on
        // glass: the row, the toolbar and the seat are laid out in the safe
        // area, so the status bar keeps its own strip of the page.
        ZStack(alignment: .top) {
            CanvasHost(editor: editor)
                .ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0 }
                .dropDestination(for: DroppedOnPage.self) { dropped, point in workspace.drop(dropped, in: editor, at: point) } isTargeted: {
                    workspace.tab(isOver: $0, tabPlace)
                }
                // Below the selection where there is room, as the mock has it.
                .popover(item: selectionAsk, attachmentAnchor: .rect(.rect(editor.selectionAsk?.frame ?? .zero)), arrowEdge: .top) { selection in
                    if let ask = workspace.tabs.first(where: { $0.id == editor.notebookID })?.ask {
                        DensePopoverContent { SelectionAskCard(editor: editor, ask: ask, selection: selection) }
                            .presentationCompactAdaptation(.popover)
                            .presentationBackground { FrostedPresentation() }
                    }
                }
                .background {
                    // Its own view: two popovers off one view put up one.
                    Color.clear.frostedPopover(
                        isPresented: isColoringSelection,
                        attachmentAnchor: .rect(.rect(editor.selectionColoring?.frame ?? .zero)), arrowEdge: .top
                    ) {
                        ColorPanel(editor: editor, use: .selection) { editor.dismissSelectionColoring() }
                    }
                }
                .background {
                    Color.clear.macaronBubble(
                        isPresented: isShowingLink, attachmentAnchor: .rect(.rect(editor.linkCard?.frame ?? .zero)),
                        arrowEdge: (editor.linkCard?.frame.maxY ?? 0) + LinkCardView.height < canvasSize.height ? .top : .bottom
                    ) {
                        LastShown(value: editor.linkCard) { LinkCardView(editor: editor, card: $0) }
                    }
                }
                .background {
                    Color.clear.macaronBubble(
                        isPresented: isChangingSideTab, attachmentAnchor: .rect(.rect(editor.sideTabCard?.frame ?? .zero)), arrowEdge: .trailing
                    ) {
                        LastShown(value: editor.sideTabCard) { SideTabCardView(editor: editor, card: $0) }
                    }
                }
                .background {
                    Color.clear.macaronBubble(
                        isPresented: isShowingTag, attachmentAnchor: .rect(.rect(editor.tagCard?.frame ?? .zero)), arrowEdge: .trailing
                    ) {
                        LastShown(value: editor.tagCard) { TagCardView(editor: editor, card: $0) }
                    }
                }
                .background {
                    Color.clear.macaronBubble(
                        isPresented: isDatingTasks, attachmentAnchor: .rect(.rect(editor.taskDating?.frame ?? .zero)),
                        arrowEdge: (editor.taskDating?.frame.maxY ?? 0) + TaskDayCard.height < canvasSize.height ? .top : .bottom
                    ) {
                        LastShown(value: editor.taskDating) { dating in
                            TaskDayCard(day: dating.day) { day in
                                editor.dateTasks(day)
                                if day == nil { editor.dismissTaskDating() }
                            }
                        }
                    }
                }
                .background {
                    // Off the button in the zoom window's own bar, which is
                    // the canvas's.
                    Color.clear.macaronBubble(
                        isPresented: isSettingZoomWidths, attachmentAnchor: .rect(.rect(editor.zoomWindowWidths?.frame ?? .zero)), arrowEdge: .bottom
                    ) { ZoomWindowWidths(editor: editor) }
                }
                .background {
                    Color.clear.macaronBubble(
                        isPresented: isAddressingLink, attachmentAnchor: .rect(.rect(editor.linkAddressing?.frame ?? .zero)),
                        // Above the words, away from the keyboard it brings,
                        // unless they are too near the top for it.
                        arrowEdge: (editor.linkAddressing?.frame.minY ?? 0) > LinkAddressCard.height ? .bottom : .top
                    ) {
                        LastShown(value: editor.linkAddressing) { LinkAddressCard(editor: editor, asked: $0) }
                    }
                }
            TapLabel(note: editor.tapNote, clear: chromeInsets(dock: dock).all, size: canvasSize)
                .ignoresSafeArea()
            pagesSidebar(dock: dock)
            if workspace.isArrangingChrome {
                arrangingScrim
            }
            EditorChrome(
                editor: editor,
                insert: insertChoices,
                onPageAction: pageAction,
                requestSettings: toolSettingsRequested,
                presentedSettings: $toolSettings,
                hangLine: $chromeFoot,
                roomLine: $roomFoot,
                pagesPane: workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0,
                isPagesWide: workspace.isPagesOpen && isPagesWide,
                footLift: editor.zoomWindowLift
            )
            .environment(\.newPageRequest, $newPageRequest)
            // The root lets the library's bar run under the status bar; the
            // chrome keeps clear of it, and of the menu bar in its place.
            // Classic's bars run up under it and keep their own clear.
            .padding(.top, chromeTop)
            // Clear of the home indicator by the window's own insets, handed
            // down rather than read here: the editor moves while it opens,
            // and a safe area read off a moving view changes under it,
            // laying the chrome and the canvas out again at every frame.
            .padding(EdgeInsets(top: 0, leading: safeArea.leading, bottom: safeArea.bottom, trailing: safeArea.trailing + dock))
            // With the notebook as it opens, one motion with it, and back
            // with it as it closes, gone half way back to the cover.
            .opacity(isChromeShown && !isPicking ? 1 : 0)
            .accessibilityHidden(isPicking)
            .animation(
                MacaronCurve.motion(
                    isChromeShown ? MacaronCurve.withTheFlight : MacaronCurve.backWithTheFlight,
                    reduced: reduceMotion
                ),
                value: isChromeShown
            )
            if workspace.editorChrome.showsPageNumber, !editor.isWhiteboard { pageCount(dock: dock) }
            readingSign(dock: dock)
            answersButton(dock: dock)
            WheelOverlay(editor: editor, clear: chromeInsets(dock: dock).all, size: canvasSize)
                .ignoresSafeArea()
            writingCard(dock: dock)
            Group {
                if let failure = editor.lastSaveError {
                    RefusalBar(message: Self.message(for: failure))
                } else if let fault = editor.lastContentError {
                    // Something the page refused: without this it would be a
                    // tap that quietly did nothing. Not the red bar, which is
                    // only for a save that did not land.
                    MacaronBanner(
                        message: "That didn't work: \(fault.description)",
                        onDismiss: { editor.clearContentError() }
                    )
                    .padding(.horizontal, MacaronGlass.margin)
                }
            }
            .padding(.top, chromeTop + chromeFoot + MacaronGlass.rowGap + findRoom)
            .padding(.trailing, dock)
            .opacity(isChromeShown && !isPicking ? 1 : 0)
            presenting(dock: dock)
            besidePanel(dock: dock)
            shapeCard(dock: dock)
            colorStage(dock: dock)
            findPanel(dock: dock)
            eyedropper(dock: dock)
        }
        .environment(\.colorColumns, ColorPanel.columns(in: canvasSize.width))
        // The page is placed clear of the chrome and scrolls under it.
        .onDrawn(with: chromeInsets(dock: dock)) { editor.setChromeInsets($0.all, toolbar: $0.toolbar) }
        .modifier(ZoomWindowRoom(editor: editor, place: zoomWindowPlace(dock: dock), lift: zoomWindowLift) {
            if isFinding { workspace.find.close() }
            if isAskFloating { workspace.isAskOpen = false }
            closePanel()
        })
        // The page's spring, so the sidebar and the page it moves aside
        // arrive together, whether it opens or widens.
        .animation(reduceMotion ? MacaronCurve.reduced : MacaronCurve.pane, value: workspace.isPagesOpen)
        .animation(reduceMotion ? MacaronCurve.reduced : MacaronCurve.pane, value: isPagesWide)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: isFinding)
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: editor.isReading)
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: panelUp)
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: presentLayout(dock: dock))
        // What the card is up for, and where; what is chosen on it changes no
        // more than itself.
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: cardPlace)
        .onDrawn(with: footCover(dock: dock)) { editor.footCover = $0 }
        .onDrawn(with: presentRoom(dock: dock)) { if workspace.present.isPresenting(editor.notebookID) { workspace.present.footLine = $0 } }
        .onDrawn(with: presentLayout(dock: dock)) { if workspace.present.isPresenting(editor.notebookID) { workspace.present.layout = $0 } }
        .onDrawn(with: presentLayout(dock: dock)?.notes != nil && !hidesNotes) { editor.showAside($0) }
        .onDrawn(with: cardCover(dock: dock)) { editor.setCardCover($0) }
        // Tapping a shape is asking for its card. One just put there from the
        // panel is not.
        .onChange(of: editor.styled?.layer.id) { _, layer in
            if let layer, layer != editor.lastInserted { closePanel() }
        }
        .onChange(of: editor.isReading) { _, isReading in
            if isReading, openPanel != .calendars { closePanel() }
        }
        // One floating panel at a time: Find, a floating Ask pane, the zoom
        // window, the Writing card, Elements, Calendars and Layers each put the
        // others away as they come.
        // The lasso a question is about wears the composer's light with it.
        .onChange(of: workspace.tabs.first { $0.id == editor.notebookID }?.ask.workingLasso) { old, new in
            if let old { editor.showAsking(false, on: old) }
            if let new { editor.showAsking(true, on: new) }
        }
        .onChange(of: isFinding) { _, isFinding in
            guard isFinding else { return }
            closePanel()
            toolSettings = nil
            isPagesWide = false
            editor.setZoomWindow(out: false)
            if isAskFloating { workspace.isAskOpen = false }
        }
        .onChange(of: isAskFloating) { _, isFloating in
            guard isFloating else { return }
            if isFinding { workspace.find.close() }
            editor.setZoomWindow(out: false)
            closePanel()
        }
        .onChange(of: isPagesWide) { _, isWide in
            if isWide, isFinding { workspace.find.close() }
            if isWide { closePanel() }
        }
        .onDisappear { if isFinding { workspace.find.close() } }
        .onChange(of: workspace.isPagesOpen) { _, isOpen in
            if !isOpen { isPagesWide = false }
        }
        // A notebook leaving for Home takes its grid back to a sidebar, at
        // once rather than in a motion of its own under the flight.
        .onChange(of: isChromeShown) { _, isShown in
            if !isShown, isFinding { workspace.find.close() }
            guard !isShown, isPagesWide else { return }
            var narrowing = Transaction()
            narrowing.disablesAnimations = true
            withTransaction(narrowing) { isPagesWide = false }
        }
        .onAppear {
            if LaunchHooks.arguments.contains("-TNSelectLasso") { editor.selectLasso() }
            switch LaunchScene.current.sheet {
            // Share opens off the open tab, which asks for it itself.
            case .export: break
            // Late, below: widened while the notebook is still flying out
            // of its cover, the panel's layout stuck half way.
            case .navigator: break
            // Late, below: two notebooks open one after the other, and a
            // sheet off the first goes when the second comes to the front.
            case .addPage, .paper, .customize, .editTemplate, .saveTemplate: break
            case .addPagePopover:
                // Late, below: a popover asked for in the first pass is not
                // shown.
                break
            case .linkTarget: isPickingLinkTarget = true
            case .settings, nil: break
            }
        }
        .task {
            // Late, as the colour tray's is: a dialog asked for in the first
            // pass is not shown.
            if LaunchScene.current.sheet == .navigator {
                try? await Task.sleep(for: .seconds(1.5))
                workspace.isPagesOpen = true
                isPagesWide = true
            }
            await stageTemplatesForLaunch()
            await stageRecordingsForLaunch()
            #if DEBUG
            if let pull = LaunchScene.current.pull {
                try? await Task.sleep(for: .seconds(1.5))
                editor.holdPullForScreenshot(CGFloat(pull))
            }
            if let zoom = LaunchScene.current.zoom {
                try? await Task.sleep(for: .seconds(1.5))
                editor.zoomForScreenshot(zoom)
            }
            if let degrees = LaunchScene.current.ruler {
                try? await Task.sleep(for: .seconds(1.5))
                editor.setRuler(out: true)
                editor.turnRulerForScreenshot(to: degrees)
            }
            if LaunchScene.current.zoomWindow {
                try? await Task.sleep(for: .seconds(1.5))
                editor.setZoomWindow(out: true)
            }
            if let shot = LaunchScene.current.wheel {
                try? await Task.sleep(for: .seconds(2))
                let setup = WheelSetup(options: workspace.pencil.wheel, hand: workspace.pencil.hand)
                editor.showWheelForScreenshot(
                    at: CGPoint(x: shot.x * canvasSize.width, y: shot.y * canvasSize.height), pointingAt: shot.place, setup: setup
                )
            }
            #endif
        }
        .onChange(of: newPageRequest) { _, request in
            if let request { show(request) }
        }
        .onChange(of: workspace.menuAsk) { _, ask in answer(ask) }
        .modifier(ElementNaming(editor: editor, save: save))
        .modifier(PlannerCalendars(editor: editor, desk: workspace.calendars))
        .sheet(item: Bindable(editor).cardDraft) { CardSheet(draft: $0, save: save) }
        .sheet(isPresented: $isAddingPage, onDismiss: { newPageRequest = nil }) { [newPageRequest] in
            TemplateSheet(editor: editor, purpose: .add(newPageRequest?.place ?? .after))
        }
        // The photo leg waits for the sheet to go: it presents a second one,
        // and two presentations in one frame do not both survive.
        .sheet(isPresented: $isChangingPaper, onDismiss: pickPaperPhoto) {
            TemplateSheet(editor: editor, purpose: .change) { isPaperPhotoPending = true }
        }
        .sheet(item: $templateDraft) { SaveTemplateSheet(editor: editor, draft: $0) }
        .photosPicker(
            isPresented: $isPickingPhoto, selection: $photoItems, maxSelectionCount: photoDestination.most, selectionBehavior: .ordered, matching: .images
        )
        // A cover, not a sheet: on iPad a sheet is a centred card, and a camera
        // preview letterboxed inside one is wrong. Insert's Take a photo row
        // opens it the way the other rows open their sheets.
        .fullScreenCover(isPresented: $isTakingPhoto) {
            CameraCapture(onFinish: capture)
                .ignoresSafeArea()
        }
        // A cover for the same reason, and one more: the scanner expects to
        // own the screen, and its corner-drag affordances are cramped inside a
        // card.
        .fullScreenCover(isPresented: $isScanning) {
            DocumentScanner(onFinish: scanned, onFailure: scanFailed)
                .ignoresSafeArea()
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            // Now: they may take a while to come down, and by then the picker
            // may be up for something else, or another page be read.
            let destination = photoDestination, page = editor.currentPageID
            Task { await importPhotos(items, to: destination, on: page) }
        }
        .fileImporter(isPresented: $isPickingPDF, allowedContentTypes: [.pdf] + ImportReader.office, allowsMultipleSelection: false) { result in
            Task { await importPDF(result) }
        } onCancellation: {
            newPageRequest = nil
        }
        .sheet(isPresented: $isPickingLinkTarget) {
            LinkTargetPicker(workspace: workspace, editor: editor)
        }
        .sheet(item: Bindable(editor).linkEditing) { LinkTargetPicker(workspace: workspace, editor: editor, editing: $0) }
        .sheet(isPresented: isAskingForFonts) { [asked = editor.fontsAsk] in
            if let asked { FontSheet(editor: editor, asked: asked) }
        }
        .sheet(item: exportDraft) { ExportOptionsSheet(editor: editor, draft: $0, tab: tabName, style: workspace.boardExport.style) }
    }

    private var hasInsert: Bool {
        let place = workspace.arrangement[workspace.editorChrome.layout].over(editor).place(of: .insert)
        return place != nil && place != .tray
    }

    private var chromeTop: CGFloat {
        workspace.editorChrome.layout == .classic ? 0 : MacaronGlass.top(belowSafeArea: windowSafeTop)
    }

    // MARK: The pages and the chrome over the canvas

    /// The pages, flush with the leading edge from under the chrome's foot
    /// to the screen's, sliding in from that edge; a toolbar standing on
    /// that edge stands beside it. Widened, it runs over the page to the far
    /// edge or to a docked Ask pane, and the page stays where the narrow
    /// sidebar left it.
    @ViewBuilder private func pagesSidebar(dock: CGFloat) -> some View {
        if workspace.isPagesOpen {
            let meetsBars = pagesMeetBars
            PagesSidebar(
                editor: editor,
                width: isPagesWide ? wideSidebarWidth(dock: dock) : sidebarWidth(dock: dock),
                isWide: $isPagesWide,
                outset: EdgeInsets(
                    top: 0,
                    leading: safeArea.leading,
                    bottom: safeArea.bottom,
                    trailing: isPagesWide && dock == 0 ? safeArea.trailing : 0
                ),
                meetsBars: meetsBars,
                onClose: { workspace.isPagesOpen = false },
                pane: Bindable(workspace).sidebarPane
            )
            .padding(.top, chromeTop + chromeFoot + (meetsBars ? 0 : MacaronGlass.rowGap))
            // No wider than there is room for: widened it is as wide as the
            // canvas was, and holding the canvas to that, turned upright, it
            // left all of it wider than the screen.
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(isChromeShown && !isPicking ? 1 : 0)
            .transition(.arrive(from: .leading, reduced: reduceMotion))
        }
    }

    private var isFinding: Bool { workspace.find.notebook == editor.notebookID }

    private var isAskFloating: Bool {
        workspace.isAskOpen && !editor.isWhiteboard && (workspace.askPlacement == .floating || !AskLayout.canDock(in: canvasSize.width))
    }

    /// What Find's panel takes under the chrome while it is up, which the
    /// page makes room for as it does for a bar.
    private var findRoom: CGFloat { isFinding ? max(findHeight, GlassMetrics.editor.capsule) + MacaronGlass.rowGap : 0 }

    /// Find's panel, under the chrome at the trailing side, beside a docked
    /// Ask pane and a toolbar standing on that edge.
    @ViewBuilder private func findPanel(dock: CGFloat) -> some View {
        if isFinding {
            FindPanel(editor: editor)
                .onHeight { findHeight = $0 }
                .frame(maxWidth: FindPanel.width)
                .padding(.top, chromeTop + chromeFoot + MacaronGlass.rowGap)
                .padding(.leading, safeArea.leading + MacaronGlass.margin)
                .padding(.trailing, safeArea.trailing + MacaronGlass.margin + sideToolbar(.trailing, dock: dock) + dock)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .opacity(isChromeShown && !isPicking ? 1 : 0)
                .transition(.arrive(from: .top, reduced: reduceMotion))
        }
    }

    /// What can be done with a selection's writing, beside it. One floating
    /// panel at a time, as with Find: it puts the others away as it comes, and
    /// goes when one of them does.
    private func writingCard(dock: CGFloat) -> some View {
        WritingCardLayer(
            editor: editor, clear: chromeInsets(dock: dock).all, size: canvasSize,
            isCovered: isFinding || panelUp != nil || isAskFloating || isPagesWide || editor.isZoomWindowOut || !isChromeShown,
            read: { ink, isBoard in await workspace.reader.lines(writtenIn: ink, onBoard: isBoard) },
            formula: editor.handwriting == nil ? nil : FormulaReader.current
        ) {
            toolSettings = nil
            isPagesWide = false
            if isFinding { workspace.find.close() }
            if isAskFloating { workspace.isAskOpen = false }
            closePanel()
        }
        .ignoresSafeArea()
        .opacity(isPicking ? 0 : 1)
    }

    // MARK: Presenting

    /// Where presenting stands round the page, or nil while this notebook is
    /// not presented.
    private func presentLayout(dock: CGFloat) -> PresentLayout? {
        let desk = workspace.present
        guard desk.isPresenting(editor.notebookID), canvasSize.width > 0 else { return nil }
        return PresentLayout(
            room: CGSize(width: clearWidth(dock: dock), height: canvasSize.height), mode: desk.options.mode, wantsNotes: desk.options.showsNotes,
            isShared: panelUp != nil || isFinding || isAskFloating || isPagesWide || workspace.isArrangingChrome, isWriting: editor.showsZoomWindow
        )
    }

    /// My notes are for no screen but this one, and this one is on another.
    private var hidesNotes: Bool { (isCaptured || LaunchScene.current.present == .captured) && !workspace.present.showsNotesWhileCaptured }

    /// What its bar and My notes take at the foot of the page, over a toolbar
    /// along the bottom.
    private func presentRoom(dock: CGFloat) -> CGFloat {
        guard let layout = presentLayout(dock: dock) else { return 0 }
        return presentBarRoom(layout) + (layout.notes.map { $0 + MacaronGlass.rowGap } ?? 0)
    }

    private func presentBarRoom(_ layout: PresentLayout) -> CGFloat { layout.controls == .bar ? GlassMetrics.editor.capsule + MacaronGlass.rowGap : 0 }

    @ViewBuilder private func presenting(dock: CGFloat) -> some View {
        if let layout = presentLayout(dock: dock) {
            let desk = workspace.present, isSide = layout.controls == .side
            let leading = safeArea.leading + sideToolbar(.leading, dock: dock) + (workspace.isPagesOpen && !isPagesWide ? sidebarWidth(dock: dock) : 0)
            let trailing = safeArea.trailing + sideToolbar(.trailing, dock: dock) + dock
            let foot = safeArea.bottom + MacaronGlass.margin + parkedToolbar(.bottom, dock: dock)
            Group {
                if isSide {
                    PresentColumn(editor: editor, desk: desk, layout: layout)
                        .frame(width: PresentLayout.side)
                        .padding(.top, chromeTop + chromeFoot + MacaronGlass.rowGap)
                        .padding(.trailing, trailing + MacaronGlass.margin)
                        .padding(.bottom, foot)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .transition(.arrive(from: .trailing, reduced: reduceMotion))
                } else {
                    PresentBar(editor: editor, desk: desk, layout: layout, room: canvasSize.width - leading - trailing - 2 * MacaronGlass.margin)
                        .padding(EdgeInsets(top: 0, leading: leading, bottom: foot + editor.zoomWindowLift, trailing: trailing))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.arrive(from: .bottom, reduced: reduceMotion))
                }
                if let notes = layout.notes {
                    PresentNotes(editor: editor, desk: desk, isCaptured: hidesNotes)
                        .frame(height: notes)
                        .padding(EdgeInsets(
                            top: 0, leading: leading + MacaronGlass.margin, bottom: foot + presentBarRoom(layout),
                            trailing: trailing + MacaronGlass.margin + (isSide ? PresentLayout.side + MacaronGlass.rowGap : 0)
                        ))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.arrive(from: .bottom, reduced: reduceMotion))
                }
            }
            .opacity(isChromeShown && !isPicking ? 1 : 0)
        }
    }

    // MARK: Elements

    /// Up, and nothing that came after it. What comes takes its place in the
    /// same step, so the page makes room once and not for a moment of both.
    /// The tray of Customize toolbar stands where it does.
    private var panelUp: BesidePanel? {
        guard let openPanel, !workspace.isArrangingChrome, !isFinding, !isAskFloating, !editor.showsZoomWindow, !isPagesWide, openPanel == .calendars || !editor.isReading else { return nil }
        return openPanel
    }

    private var isElementsUp: Bool { panelUp == .elements }

    /// What stands beside the page while it is worked on, one at a time.
    private enum BesidePanel {
        case elements, calendars, layers

        @MainActor var width: CGFloat {
            switch self {
            case .elements: ElementsPanel.Place.width
            case .calendars: CalendarsPanel.width
            case .layers: LayersPanel.width
            }
        }
    }

    private func closePanel() {
        guard openPanel != nil else { return }
        elementsQuery = nil
        openPanel = nil
    }

    private func showElements() {
        guard openPanel != .elements else { return }
        elementsQuery = nil
        guard elementsTab == nil else {
            bringUp(.elements)
            return
        }
        // Which tab it first opens on is what is saved to say.
        Task {
            await workspace.elements.reload()
            if elementsTab == nil { elementsTab = .first(hasElements: !workspace.elements.elements.isEmpty) }
            if !editor.isReading { bringUp(.elements) }
        }
    }

    /// With what else floats put away in the same step.
    private func bringUp(_ panel: BesidePanel) {
        if isFinding { workspace.find.close() }
        if isAskFloating { workspace.isAskOpen = false }
        editor.setZoomWindow(out: false)
        toolSettings = nil
        isPagesWide = false
        elementsQuery = nil
        openPanel = panel
    }

    /// What the panel or a shape's card takes of the foot of the page, which
    /// what else stands there stands over.
    private func footCover(dock: CGFloat) -> CGFloat {
        let panel = panelRoom(dock: dock).foot
        if panel > 0 { return panel - MacaronGlass.margin + MacaronGlass.rowGap }
        return cardPlace == .bottom && cardHeight > 0 ? cardHeight + MacaronGlass.rowGap : 0
    }

    /// Keeps a card made here, and says where it is reviewed.
    private func save(_ draft: CardDraft) async -> Bool {
        guard let card = draft.made(at: .now), await workspace.cards.keep([card], files: draft.files, in: draft.notebook) else { return false }
        let clear = CGRect(origin: .zero, size: canvasSize).inset(by: chromeInsets(dock: 0).all)
        editor.madeCard(near: CGRect(x: clear.midX, y: clear.midY, width: 0, height: 0))
        return true
    }

    /// Keeps what was selected, and shows it where it went: in the panel when
    /// that is up, in a word over the page when it is not. Answers why it was
    /// refused, for what the panel does not say itself.
    private func save(_ draft: ElementDraft, named name: String) async -> String? {
        guard let assets = await editor.assets(of: draft) else { return nil }
        guard await workspace.elements.save(draft.drawing, named: name, assets: assets) != nil else {
            guard !isElementsUp else { return nil }
            defer { workspace.elements.refusal = nil }
            return workspace.elements.refusal
        }
        if isElementsUp {
            elementsTab = .mine
        } else {
            let clear = CGRect(origin: .zero, size: canvasSize).inset(by: chromeInsets(dock: 0).all)
            editor.savedElement(near: CGRect(x: clear.midX, y: clear.midY, width: 0, height: 0))
        }
        return nil
    }

    /// The room between the pages sidebar and a docked Ask pane.
    private func clearWidth(dock: CGFloat) -> CGFloat {
        room(dock: dock) - safeArea.leading - safeArea.trailing - (workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0)
    }

    /// The panel's own size where it is, and none while it is not up.
    private func panelRoom(dock: CGFloat) -> (place: ElementsPanel.Place, side: CGFloat, foot: CGFloat) {
        let place = ElementsPanel.Place(room: clearWidth(dock: dock))
        guard let panelUp else { return (place, 0, 0) }
        switch place {
        case .side: return (place, panelUp.width + MacaronGlass.margin, 0)
        case .foot: return (place, 0, (panelUp == .elements ? elementsHeight : listHeight) + MacaronGlass.margin)
        }
    }

    @ViewBuilder private func besidePanel(dock: CGFloat) -> some View {
        if let panelUp {
            let takes = panelRoom(dock: dock), isSide = takes.place == .side
            Group {
                switch panelUp {
                case .elements:
                    ElementsPanel(
                        editor: editor, place: takes.place,
                        tab: Binding { elementsTab ?? .shapes } set: { elementsTab = $0 }, query: $elementsQuery, close: closePanel
                    )
                    .onHeight(of: takes.place) { if $0 == .foot { elementsHeight = $1 } }
                case .calendars:
                    CalendarsPanel(editor: editor, desk: workspace.calendars, place: takes.place, close: closePanel)
                        // Half the page is for the page.
                        .frame(maxHeight: isSide ? nil : min(320, canvasSize.height * 0.42))
                        .onHeight(of: takes.place) { if $0 == .foot { listHeight = $1 } }
                case .layers:
                    LayersPanel(editor: editor, close: closePanel)
                        .frame(maxHeight: isSide ? nil : min(320, canvasSize.height * 0.42))
                        .onHeight(of: takes.place) { if $0 == .foot { listHeight = $1 } }
                }
            }
                .frame(width: isSide ? panelUp.width : nil)
                .frame(maxWidth: isSide ? nil : 720)
                .padding(.top, chromeTop + chromeFoot + MacaronGlass.rowGap)
                .padding(.leading, safeArea.leading + MacaronGlass.margin + sideToolbar(.leading, dock: dock) + (workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0))
                .padding(.trailing, safeArea.trailing + MacaronGlass.margin + sideToolbar(.trailing, dock: dock) + dock)
                .modifier(OverKeyboard(
                    foot: safeArea.bottom + MacaronGlass.margin + sideToolbar(.bottom, dock: dock), isOn: elementsQuery != nil, alignment: isSide ? .topTrailing : .bottom
                ))
                .opacity(isChromeShown && !isPicking ? 1 : 0)
                .transition(.arrive(from: isSide ? .trailing : .bottom, reduced: reduceMotion))
        }
    }

    /// How far in from the canvas's top or its foot the card reaches, with a gap
    /// past it, for the page to be scrolled clear of it.
    private func cardCover(dock: CGFloat) -> UIEdgeInsets {
        guard let cardPlace, cardHeight > 0 else { return .zero }
        let height = cardHeight + MacaronGlass.rowGap
        guard cardPlace == .bottom else {
            return UIEdgeInsets(top: chromeTop + chromeFoot + MacaronGlass.rowGap + findRoom + height, left: 0, bottom: 0, right: 0)
        }
        let foot = safeArea.bottom + MacaronGlass.margin + sideToolbar(.bottom, dock: dock) + editor.zoomWindowLift
        return UIEdgeInsets(top: 0, left: 0, bottom: foot + height, right: 0)
    }

    /// Where the card is, or nil while there is none: not over the panel,
    /// which stays up while things are put on the page, one after another.
    private var cardPlace: VerticalAlignment? {
        guard let styled = editor.styled, panelUp == nil, !isPicking, !editor.isReading, !workspace.isArrangingChrome else { return nil }
        return styled.isLow ? .top : .bottom
    }

    /// At the foot of the page, or at its top while what it is for is at the
    /// foot.
    @ViewBuilder private func shapeCard(dock: CGFloat) -> some View {
        if let cardPlace, let styled = editor.styled {
            let isTop = cardPlace == .top
            ShapeCard(editor: editor, selection: styled, width: clearWidth(dock: dock) - 2 * MacaronGlass.margin)
                .onHeight { cardHeight = $0 }
                .padding(.top, chromeTop + chromeFoot + MacaronGlass.rowGap + findRoom)
                .padding(.leading, safeArea.leading + sideToolbar(.leading, dock: dock) + (workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0))
                .padding(.trailing, safeArea.trailing + sideToolbar(.trailing, dock: dock) + dock)
                // Over the zoom window, whose hand it would be under.
                .padding(.bottom, safeArea.bottom + MacaronGlass.margin + sideToolbar(.bottom, dock: dock) + editor.zoomWindowLift)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTop ? .top : .bottom)
                .opacity(isChromeShown ? 1 : 0)
                .transition(.arrive(from: isTop ? .top : .bottom, reduced: reduceMotion))
                .id(isTop)
        }
    }

    /// Not while the bars are arranged, which shows them all.
    private var showsReadingSign: Bool { editor.isReading && !workspace.isArrangingChrome }

    /// Over the foot of the page, in the middle of what is seen of it.
    @ViewBuilder private func readingSign(dock: CGFloat) -> some View {
        if showsReadingSign {
            ReadingSign { editor.setReading(false) }
                .padding(.leading, safeArea.leading + sideToolbar(.leading, dock: dock) + (workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0))
                .padding(.trailing, safeArea.trailing + sideToolbar(.trailing, dock: dock) + dock)
                .padding(.bottom, safeArea.bottom + MacaronGlass.margin + parkedToolbar(.bottom, dock: dock) + presentRoom(dock: dock))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .opacity(isChromeShown && !isPagesWide ? 1 : 0)
                .transition(.arrive(from: .bottom, reduced: reduceMotion))
        }
    }

    /// The palette kept on the page, and what was done to the colors last.
    private func colorStage(dock: CGFloat) -> some View {
        var clear = chromeInsets(dock: dock).all
        clear.bottom += editor.zoomWindowLift + footCover(dock: dock)
        return ColorStage(
            editor: editor, clear: clear, size: canvasSize,
            isAway: !isChromeShown || isPicking || isPagesWide || editor.isReading || workspace.isArrangingChrome || presentLayout(dock: dock) != nil
        )
        .ignoresSafeArea()
    }

    private var isPicking: Bool { editor.colorPick != nil }

    /// The eyedropper, over the page and what the chrome leaves of it. It is
    /// of the page as it was: whatever changes that puts it away.
    @ViewBuilder private func eyedropper(dock: CGFloat) -> some View {
        if let pick = editor.colorPick {
            EyedropperOverlay(
                picture: pick.picture,
                clear: EdgeInsets(top: safeArea.top, leading: safeArea.leading, bottom: safeArea.bottom, trailing: safeArea.trailing + dock)
            ) { editor.endColorPick(with: $0) }
            .ignoresSafeArea()
            .id(pick.id)
            .onChange(of: canvasSize) { editor.endColorPick(with: nil) }
            .onChange(of: editor.currentPageID) { editor.endColorPick(with: nil) }
            .onChange(of: editor.navigatorPages[editor.currentPageIndex].version) { editor.endColorPick(with: nil) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { editor.endColorPick(with: nil) }
            }
        }
    }

    /// Where you are, in the bottom-left corner the chrome leaves the page:
    /// beside the pages sidebar and a toolbar standing on the leading edge,
    /// above one along the bottom. A docked Ask pane is at the other edge.
    private func pageCount(dock: CGFloat) -> some View {
        let pages = workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0
        // Beside the read only sign where there is room for both, over it
        // where there is not.
        let hasRoom = canvasSize.width - pages - dock >= 600
        return PageCount(editor: editor)
            .padding(.leading, safeArea.leading + MacaronGlass.margin + sideToolbar(.leading, dock: dock) + pages)
            .padding(.bottom, safeArea.bottom + MacaronGlass.margin + (hasRoom ? parkedToolbar(.bottom, dock: dock) : sideToolbar(.bottom, dock: dock)) + editor.zoomWindowLift + footCover(dock: dock))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .allowsHitTesting(false)
            // Not over every page at once, which shows where you are itself, nor
            // beside presenting's own.
            .opacity(isChromeShown && !isPagesWide && !isPicking && presentLayout(dock: dock) == nil ? 1 : 0)
    }

    /// In the middle of the foot of the page, between what stands at its
    /// sides, and above a toolbar along the bottom.
    private func answersButton(dock: CGFloat) -> some View {
        let clear = chromeInsets(dock: dock).all
        return AnswersButton(editor: editor)
            .padding(EdgeInsets(
                top: 0, leading: clear.left, bottom: max(clear.bottom, MacaronGlass.margin) + MacaronGlass.rowGap + (panelUp != nil ? 0 : footCover(dock: dock)), trailing: clear.right
            ))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .opacity(isChromeShown && !isPagesWide && !workspace.isArrangingChrome ? 1 : 0)
    }

    /// From the leading edge to the far one, or to a docked Ask pane; a
    /// toolbar at a side steps away while it is this wide. Never narrower
    /// than the sidebar.
    private func wideSidebarWidth(dock: CGFloat) -> CGFloat {
        let across = room(dock: dock) - safeArea.leading - (dock > 0 ? 0 : safeArea.trailing)
        return max(sidebarWidth(dock: dock), across)
    }

    /// Whether the sidebar's top meets the foot of Classic's bars: the
    /// chrome hangs nothing under them, so its foot is theirs.
    private var pagesMeetBars: Bool {
        guard workspace.editorChrome.layout == .classic else { return false }
        return chromeFoot <= ClassicChrome.barsBottom(below: MacaronGlass.top(belowSafeArea: windowSafeTop)) + 0.5
    }

    /// While the chrome's edit mode is open the page goes quiet under a
    /// scrim, which takes every touch the chrome does not, the
    /// Pencil's included, so the canvas takes none; a tap on it closes the
    /// edit mode, as a tap on the Home Screen's wallpaper does.
    private var arrangingScrim: some View {
        workspace.theme.arrangeScrim
            .ignoresSafeArea()
            .contentShape(.rect)
            .onTapGesture {
                workspace.arrangeChrome(false, reduced: reduceMotion)
            }
            .accessibilityHidden(true)
            .transition(.opacity)
    }

    /// The width the chrome is laid out in: the canvas's, less the docked
    /// Ask pane's.
    private func room(dock: CGFloat) -> CGFloat { canvasSize.width - dock }

    /// No wider than a third of the room, so a page stays beside it in a
    /// narrow window.
    private func sidebarWidth(dock: CGFloat) -> CGFloat {
        guard canvasSize.width > 0 else { return PagesSidebar.width }
        return min(PagesSidebar.width, room(dock: dock) / 3)
    }

    /// How far a toolbar parked on `slot` reaches into the canvas, with the
    /// gap beside it: the top row's, or Classic's capsule of pens when its
    /// tool row has no room to hold them.
    private func sideToolbar(_ slot: ToolbarSlot, dock: CGFloat) -> CGFloat {
        parkedToolbar(slot, dock: dock)
            + (slot == .bottom ? (showsReadingSign ? GlassMetrics.editor.capsule + MacaronGlass.rowGap : 0) + presentRoom(dock: dock) : 0)
    }

    /// The toolbar's share of that. The rest, at the foot, is the sign that
    /// says the notebook is open to read only, which stands over a toolbar
    /// parked there.
    private func parkedToolbar(_ slot: ToolbarSlot, dock: CGFloat) -> CGFloat {
        guard workspace.toolbarSlot == slot else { return 0 }
        let layout = workspace.editorChrome.layout
        let placement = workspace.arrangement[layout].over(editor)
        // A bar with nothing on it is not drawn, but in the edit mode.
        let parked: ChromePlace = layout == .classic ? .style : .toolbar
        if placement.items(in: parked).isEmpty, !workspace.isArrangingChrome { return 0 }
        if layout == .classic,
           ClassicChrome.holdsToolbar(in: room(dock: dock), placement: placement, editor: editor, workspace: workspace, theme: workspace.theme) {
            return 0
        }
        return GlassMetrics.editor.capsule + MacaronGlass.rowGap
    }

    /// How far in from each edge the chrome covers the canvas, all of it
    /// and the toolbar's share: the bars or the row above, with a gap under
    /// them; a toolbar parked on a side or at the foot, or on a line of its
    /// own under the row; the pages sidebar; the docked Ask pane; and the
    /// home indicator. The canvas places the page inside these and lets it
    /// scroll under them, and makes room for the toolbar's share only while
    /// the whole page is in view (`Docs/Contract.md`, *Navigation and the
    /// window*).
    private func chromeInsets(dock: CGFloat) -> CanvasChrome {
        let gap = MacaronGlass.rowGap
        let present = presentLayout(dock: dock)
        // My notes are a panel under the page, which it always has room above.
        let notes = present?.notes.map { $0 + gap } ?? 0
        let sides = (
            leading: sideToolbar(.leading, dock: dock),
            trailing: sideToolbar(.trailing, dock: dock),
            bottom: sideToolbar(.bottom, dock: dock) - notes
        )
        // The sidebar is flush with the edge, and the page keeps a gap
        // beside it, and on its other side too, so it sits between the two
        // rather than against the edge. A toolbar standing at either edge
        // takes the place of that gap with its own reach.
        let pane = workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0
        let besidePane: CGFloat = workspace.isPagesOpen ? gap : 0
        let elements = panelRoom(dock: dock)
        let beside = max(elements.side, present?.controls == .side ? PresentLayout.side + MacaronGlass.margin : 0)
        let room = UIEdgeInsets(
            top: chromeTop + roomFoot + gap + findRoom,
            left: safeArea.leading + pane + besidePane,
            bottom: safeArea.bottom + elements.foot + (notes > 0 ? notes + MacaronGlass.margin : 0),
            right: safeArea.trailing + dock + max(besidePane, beside > 0 ? beside + gap : 0)
        )
        let toolbar = UIEdgeInsets(
            // Only while it is parked there: carried from another slot, the
            // row makes it a line it does not yet stand in.
            top: workspace.toolbarSlot == .top ? max(0, chromeFoot - roomFoot) : 0,
            left: sides.leading > 0 ? MacaronGlass.margin + sides.leading - besidePane : 0,
            bottom: sides.bottom > 0 ? (notes > 0 ? 0 : MacaronGlass.margin) + sides.bottom : 0,
            right: sides.trailing > 0 ? MacaronGlass.margin + sides.trailing - besidePane : 0
        )
        return CanvasChrome(room: room, toolbar: toolbar)
    }

    /// Where the zoom window stands: along the foot of the canvas, as far
    /// from it as from the sides, beside the pages sidebar, a docked Ask pane
    /// and a toolbar standing at a side. What else stands at the foot stands
    /// over it, so that the hand writing in it rests on nothing.
    private func zoomWindowPlace(dock: CGFloat) -> CGRect? {
        let pages = workspace.isPagesOpen ? sidebarWidth(dock: dock) : 0
        return ZoomWindowPlace.rect(
            in: canvasSize,
            left: safeArea.leading + pages + MacaronGlass.margin + parkedToolbar(.leading, dock: dock),
            right: safeArea.trailing + dock + MacaronGlass.margin + parkedToolbar(.trailing, dock: dock),
            margin: max(safeArea.bottom, MacaronGlass.margin)
        )
    }

    /// How much higher than its own place, a margin over the safe area, what
    /// stands at the foot goes for a zoom window at `place`.
    private func zoomWindowLift(_ place: CGRect) -> CGFloat {
        max(0, canvasSize.height - place.minY + MacaronGlass.rowGap - safeArea.bottom - MacaronGlass.margin)
    }

    private var insertChoices: InsertChoices { InsertChoices(groups: workspace.insertRows(in: editor), choose: insert) }

    /// What the menu bar asks of the notebook in front.
    private func answer(_ ask: Workspace.MenuAsk?) {
        guard let ask, workspace.activeTabID == editor.notebookID else { return }
        switch ask.what {
        case .insert(let row): insert(row)
        case .page(let action): pageAction(action)
        case .calendars: if openPanel == .calendars { closePanel() } else { bringUp(.calendars) }
        case .layers: if openPanel == .layers { closePanel() } else { bringUp(.layers) }
        case .goToPage, .sideTabs, .tags, .share, .print, .newNotebook, .newWhiteboard, .newFolder, .importFile: break
        }
    }

    /// What a row of Insert opens or starts. The date is the menu's own.
    private func insert(_ row: InsertRow) {
        let recordings = workspace.recordings
        switch row {
        case .photo:
            photoDestination = .layerOnCurrentPage
            isPickingPhoto = true
        case .camera: isTakingPhoto = true
        case .scan: isScanning = true
        case .pdf: isPickingPDF = true
        case .record: Task { await recordings.record(in: editor.notebookID) }
        case .stopRecording: Task { await recordings.recorder.stop() }
        case .link: isPickingLinkTarget = true
        case .elements: showElements()
        case .table: workspace.isPickingTable = true
        // The full panel, from the last row of the popover off Insert.
        case .addPage: isAddingPage = true
        case .date: break
        }
    }

    /// What the Classic layout's buttons ask for, opened as Insert opens it.
    private func pageAction(_ action: ChromePageAction) {
        switch action {
        case .addPage: isAddingPage = true
        case .paper: isChangingPaper = true
        case .saveTemplate: Task { await savePageAsTemplate() }
        case .trashPage: editor.moveCurrentPageToTrash()
        }
    }

    /// `-TNRecording <file>`, over the notebook in front: one being made with
    /// the sidebar on it, or with `-TNRecorded` made and open.
    private func stageRecordingsForLaunch() async {
        #if DEBUG
        guard LaunchScene.current.recording != nil else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard workspace.activeTabID == editor.notebookID, workspace.recordings.recorder.session == nil else { return }
        guard await workspace.recordings.record(in: editor.notebookID) else { return }
        if !LaunchScene.current.recordsUnseen { workspace.showRecordings(of: editor.notebookID) }
        guard LaunchScene.current.recorded else { return }
        try? await Task.sleep(for: .seconds(17))
        await workspace.recordings.recorder.stop()
        try? await Task.sleep(for: .seconds(1))
        workspace.recordings.player.play()
        try? await Task.sleep(for: .seconds(5))
        workspace.recordings.player.pause()
        #endif
    }

    /// `-TNSheet addPage|paper|customize|editTemplate|saveTemplate`, over the
    /// notebook in front.
    private func stageTemplatesForLaunch() async {
        guard let sheet = LaunchScene.current.sheet, sheet.isOfTemplates else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard workspace.activeTabID == editor.notebookID else { return }
        switch sheet {
        case .addPage: isAddingPage = true
        case .paper, .customize, .editTemplate: isChangingPaper = true
        case .saveTemplate: await savePageAsTemplate()
        default: break
        }
    }

    /// The page's paper, and what is on it as what the template prints, in
    /// a sheet to be named. The page itself is left as it is.
    private func savePageAsTemplate() async {
        guard let page = await editor.currentPageAsTemplate() else { return }
        var draft = TemplateDraft(paper: page.paper.with(artwork: nil))
        if let data = page.artwork {
            let ref = AssetRef(id: AssetID(), format: .pdf)
            draft.paper = page.paper.with(artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0, keepsColors: page.paper.artwork?.keepsColors ?? false))
            draft.size = page.geometry
            draft.asset = TemplateAsset(ref: ref, data: data)
        }
        templateDraft = draft
    }

    /// A tap on the tool already in hand asks for that tool's settings, and
    /// this is the one place that answers. A pen and the eraser open their
    /// menu, the text tool what it types with, the lasso its shape.
    private func toolSettingsRequested(_ request: ToolSettingsRequest) {
        // A second ask closes what the first opened, as a second Pencil
        // gesture does.
        if toolSettings != nil {
            toolSettings = nil
            return
        }
        toolSettings = request
    }

    // MARK: Pages

    /// What Add page's panel asks for: the pickers Insert opens, for pages
    /// that go where the panel says.
    private func show(_ request: NewPageRequest) {
        switch request.source {
        case .templates: isAddingPage = true
        case .image:
            // Kept by the destination: the photo picker doesn't say when it
            // is put away.
            newPageRequest = nil
            photoDestination = .newPage(request.place)
            isPickingPhoto = true
        case .scan: isScanning = true
        case .camera: isTakingPhoto = true
        case .pdf: isPickingPDF = true
        }
    }

    /// Where the panel said, once: the next request may come from Insert,
    /// which says nothing.
    private func takeNewPagePlace() -> EditorViewModel.NewPagePlace? {
        defer { newPageRequest = nil }
        return newPageRequest?.place
    }

    private func pickPaperPhoto() {
        guard isPaperPhotoPending else { return }
        isPaperPhotoPending = false
        photoDestination = .paperForCurrentPage
        isPickingPhoto = true
    }

    // MARK: Imports

    private func importPhotos(_ items: [PhotosPickerItem], to destination: PhotoDestination, on page: PageID) async {
        var photos: [Data] = []
        // Those that can be read come in, whatever became of the others.
        let refusal = items.count == 1 ? "That photo couldn't be read." : "Some photos couldn't be read."
        for item in items {
            do {
                if let data = try await item.loadTransferable(type: Data.self) { photos.append(data) } else { workspace.banner = refusal }
            } catch {
                workspace.say(refusal, because: error)
            }
        }
        guard let first = photos.first else { return }
        switch destination {
        case .layerOnCurrentPage: await editor.importImages(photos, on: page)
        case .paperForCurrentPage: await editor.setPaper(photo: first, on: page)
        case .newPage(let place): await editor.addPages(place, photos: photos)
        }
    }

    /// A camera photo, onto the current page as a layer, or as a page of its
    /// own when Add page asked: the same bytes the picker hands over, from a
    /// different controller.
    ///
    /// The JPEG is at quality 1 and is immediately decoded and re-encoded as
    /// HEIC by `ImageImport.normalize`. Quality 1 is chosen against `pngData()`
    /// — several hundred milliseconds of Deflate over twelve million pixels,
    /// for eight to fourteen megabytes — and its near-flat quantization sits
    /// far below the HEIC-at-0.9 generation every photo import already takes.
    private func capture(_ image: UIImage?) {
        isTakingPhoto = false
        let place = takeNewPagePlace()
        guard let image else { return }
        guard let data = image.jpegData(compressionQuality: 1) else {
            workspace.banner = "That photo couldn't be read."
            return
        }
        Task {
            if let place { await editor.addPages(place, photos: [data]) } else { await editor.importImage(data) }
        }
    }

    /// A scan, as pages. An empty array is a cancel, which `importScan`
    /// answers by doing nothing, so there is no second test of it here.
    private func scanned(_ pages: [Data]) {
        isScanning = false
        let place = takeNewPagePlace() ?? .after
        Task { await editor.importScan(pages, place) }
    }

    /// Both ways a scan can fail arrive here: the scanner's own error, and a
    /// page that would not encode. The cover closes either way, because the
    /// scanner will not close itself.
    private func scanFailed(_ error: any Error) {
        isScanning = false
        newPageRequest = nil
        workspace.say("That scan couldn't be read.", because: error)
    }

    private func importPDF(_ result: Result<[URL], any Error>) async {
        let place = takeNewPagePlace() ?? .after
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            if ImportReader.program(of: url) != nil { return workspace.importOffice(url, into: editor, at: editor.resolve(place)) }
            do {
                await editor.importPDF(try ImportReader.read(url: url), place)
            } catch {
                workspace.say("That PDF couldn't be read.", because: error)
            }
        case .failure(let error):
            workspace.say("That PDF couldn't be read.", because: error)
        }
    }
}

/// What the chrome covers of the canvas: the room it always takes, the
/// bars and the docked panes, and the toolbar's share, which the page makes
/// room for only at its fit.
struct CanvasChrome: Equatable {
    let room: UIEdgeInsets
    let toolbar: UIEdgeInsets

    var all: UIEdgeInsets {
        UIEdgeInsets(
            top: room.top + toolbar.top, left: room.left + toolbar.left,
            bottom: room.bottom + toolbar.bottom, right: room.right + toolbar.right
        )
    }
}

/// The canvas runtime's own view controller, held for SwiftUI and never
/// reconfigured by it: the app cannot name `TNCanvas`, and a SwiftUI update
/// has no business inside a frame path. SwiftUI is given a `CanvasHolder`
/// with the canvas in it, never the canvas itself.
///
/// Nothing is done to it, a fade included: switching tabs, the page is just
/// there (`Docs/Design/Feel.md`, *Motion*).
struct CanvasHost: UIViewControllerRepresentable {
    let editor: EditorViewModel
    @Environment(Workspace.self) private var workspace
    @Environment(\.preferredPencilDoubleTapAction) private var doubleTapAction
    @Environment(\.preferredPencilSqueezeAction) private var squeezeAction

    func makeCoordinator() -> PencilGestures { PencilGestures(editor: editor, workspace: workspace) }

    func makeUIViewController(context: Context) -> CanvasHolder {
        let holder = CanvasHolder(canvas: editor.canvasHost)
        holder.take()
        context.coordinator.attach(to: holder)
        return holder
    }

    static func dismantleUIViewController(_ holder: CanvasHolder, coordinator: PencilGestures) {
        coordinator.detach()
        holder.letGo()
    }

    func updateUIViewController(_ holder: CanvasHolder, context: Context) {
        context.coordinator.doubleTapAction = SystemPencilAction(doubleTapAction, for: .doubleTap)
        context.coordinator.squeezeAction = SystemPencilAction(squeezeAction, for: .squeeze)
    }
}

/// One `CanvasHost`'s hold on its tab's canvas: a controller of its own,
/// with the canvas inside it, so SwiftUI builds and takes down the holder
/// and never the canvas.
///
/// A tab's canvas lives as long as its editor, and a host does not. When a
/// tab leaves the stage and comes back in the same pass, as a quick second
/// tap on its tab does, SwiftUI builds the tab's next host before it takes
/// the last one down. Handed the canvas itself, the last host's teardown
/// took it out of the next one: the tab kept its chrome over nothing, and
/// the library showed through as if the notebook had closed. So the newest
/// holder takes the canvas, and a holder taken down while it holds it
/// passes it to the newest one still standing, in whatever order SwiftUI
/// builds and takes them down.
final class CanvasHolder: UIViewController {
    private let canvas: UIViewController
    var holdsCanvas: Bool { canvas.parent === self }

    /// Every holder standing for each canvas, oldest first. Weak: a holder
    /// is SwiftUI's, and goes when SwiftUI lets it go.
    private static var standing: [ObjectIdentifier: [Weak]] = [:]

    private struct Weak {
        weak var holder: CanvasHolder?
    }

    init(canvas: UIViewController) {
        self.canvas = canvas
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CanvasHolder is created in code only")
    }

    /// Stands for the canvas, and takes it from whichever holder had it.
    func take() {
        let key = ObjectIdentifier(canvas)
        Self.standing[key, default: []].append(Weak(holder: self))
        embed()
    }

    /// Stands down, and passes the canvas on if it was this holder's.
    func letGo() {
        let key = ObjectIdentifier(canvas)
        let rest = (Self.standing[key] ?? []).filter { $0.holder.map { $0 !== self } ?? false }
        Self.standing[key] = rest.isEmpty ? nil : rest
        guard canvas.parent === self else { return }
        Self.detach(canvas)
        rest.last?.holder?.embed()
    }

    private func embed() {
        guard canvas.parent !== self else { return }
        Self.detach(canvas)
        addChild(canvas)
        canvas.view.frame = view.bounds
        canvas.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(canvas.view)
        canvas.didMove(toParent: self)
    }

    private static func detach(_ canvas: UIViewController) {
        guard canvas.parent != nil else { return }
        canvas.willMove(toParent: nil)
        canvas.view.removeFromSuperview()
        canvas.removeFromParent()
    }
}

/// A save that did not fully land, in the words Part 7 gives each reason.
/// Red is no theme's colour: this is the one place the chrome steps outside
/// the theme.
private struct RefusalBar: View {
    let message: String

    var body: some View {
        Text(message)
            // macaron: one-off. White on red is the same in every theme, so a failed save is never missed.
            .font(.footnote).foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            // macaron: one-off. Red is no theme's colour, so no theme can hide a failed save.
            .background(Color.red)
    }
}

extension EditorView {
    fileprivate static func message(for failure: SaveFailure) -> String {
        switch failure {
        case .insufficientSpace:
            "Not enough space to save. Your pages are still here; free some space and they'll save."
        case .io(let fault):
            "Couldn't save: \(fault.description). Retrying."
        case .pagesRefused(let pages):
            "\(pages.count) page\(pages.count == 1 ? "" : "s") couldn't be saved. Retrying."
        case .indexWithheld:
            "Saving isn't finished yet. Retrying."
        }
    }
}
