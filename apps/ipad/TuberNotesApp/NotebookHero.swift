import SwiftUI
import TNCore
import TNEditor
import TNModel
import UIKit

/// Where in the library a notebook's cover is drawn. One notebook can be on
/// screen twice — in the listing and among the recents, or in the listing
/// and the inspector — and the one a person tapped is the one it rises
/// from, so a cover is named by its notebook and its surface together.
enum CoverSurface: Hashable {
    /// The grid's cover or the list's thumbnail.
    case listing
    /// The sidebar's "Jump back in" card, which shows the top of the page.
    case recent
    /// The inspector's cover.
    case inspector
}

/// One cover on screen: a notebook's path and the surface it is drawn on.
struct CoverKey: Hashable {
    let path: String
    let surface: CoverSurface
}

/// A cover's frame in the window, as the cover last laid out, with the
/// corner it is drawn with and the part of the page it shows.
struct CoverFrame: Equatable {
    var rect: CGRect
    var radius: CGFloat
    /// The part of the page the cover shows: the middle for a cover, the
    /// top for a recent card, which is the top of the page cut wide.
    var anchor: UnitPoint
}

/// Which cover the notebook on screen rose out of and will go back into.
///
/// View state, the root's, and nothing durable: which tab is open is the
/// workspace's, and this only remembers where on screen that tab came from.
/// Only the one cover named by `tracked` reports its frame, so nothing in
/// the library measures itself while it scrolls.
@MainActor @Observable
final class NotebookHero {
    /// The coordinate space every cover's frame is read in: the window's.
    nonisolated static let space = "notebook-hero"

    /// The surface each notebook was last opened from, so going back to the
    /// library lands in the cover it came out of, and a notebook opened from
    /// a tab or a link lands in its place in the listing.
    @ObservationIgnored private var surfaces: [String: CoverSurface] = [:]

    /// The cover whose frame is being followed: the one the notebook on
    /// screen, or the one opening, belongs to.
    var tracked: CoverKey?

    /// The cover the notebook stands in for while it is out of it: hidden,
    /// so the cover does not show twice.
    var lifted: CoverKey?

    /// Where `tracked` is, as it last laid out; nil when it is not on screen.
    /// Not observed: it is read when a transition begins, and a cover
    /// moving must not redraw anything.
    @ObservationIgnored var frame: CoverFrame?

    /// The cover there is of a notebook at once, from the covers' owner
    /// (`Library.coverAtOnce`): what the notebook shows as it comes out of its
    /// cover, and on the way back until the cover has been drawn again.
    @ObservationIgnored var picture: (String) -> CGImage? = { _ in nil }

    /// What the followed cover last drew. Observed, so a cover drawn again
    /// while its notebook is on the way into it is the picture it lands on.
    private(set) var trackedPicture: CGImage?

    /// A cover drew `image` of `path`.
    func remember(_ image: CGImage, of path: String) {
        if path == tracked?.path { trackedPicture = image }
    }

    /// `path` is locked: no picture of it is kept.
    func forget(_ path: String) {
        if path == tracked?.path { trackedPicture = nil }
    }

    /// A cover was tapped: the notebook opening rises out of it.
    func opening(_ path: String, from surface: CoverSurface) {
        surfaces[path] = surface
        follow(path)
    }

    /// The cover `path` lives in, followed from now on.
    func follow(_ path: String) {
        let key = CoverKey(path: path, surface: surfaces[path] ?? .listing)
        guard key != tracked else { return }
        frame = nil
        tracked = key
        trackedPicture = picture(path)
    }

    /// The followed cover's frame, if enough of it is on screen to rise out
    /// of: a cover scrolled off, or one the lazy grid keeps out of sight, is
    /// no place to come from.
    func visibleFrame(in bounds: CGRect) -> CoverFrame? {
        guard let frame, frame.rect.width > 1, frame.rect.height > 1 else { return nil }
        let shown = frame.rect.intersection(bounds)
        guard !shown.isNull, shown.width * shown.height >= frame.rect.width * frame.rect.height * 0.5 else { return nil }
        return frame
    }
}

extension View {
    /// Marks this view as `path`'s cover on `surface`: the place a notebook
    /// opened from here rises out of, and comes back to. `radius` is the
    /// corner the cover is drawn with, and `anchor` the part of the page it
    /// shows.
    func notebookHeroSource(
        _ path: String, on surface: CoverSurface, radius: CGFloat, anchor: UnitPoint = .center
    ) -> some View {
        modifier(HeroSource(key: CoverKey(path: path, surface: surface), radius: radius, anchor: anchor))
    }
}

private struct HeroSource: ViewModifier {
    let key: CoverKey
    let radius: CGFloat
    let anchor: UnitPoint

    @Environment(NotebookHero.self) private var hero: NotebookHero?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // Hidden, not removed: its place in the grid is the place the
            // notebook comes back to. Under Reduce Motion the notebook fades
            // in over the library rather than leaving its cover, so the
            // cover stays.
            .opacity(hero?.lifted == key && !reduceMotion ? 0 : 1)
            .background {
                // Only the followed cover measures itself, so a scroll of
                // the library runs nothing per frame for the rest.
                if let hero, hero.tracked == key {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(NotebookHero.space)) } action: { rect in
                            hero.frame = CoverFrame(rect: rect, radius: radius, anchor: anchor)
                        }
                        .onDisappear { if hero.tracked == key { hero.frame = nil } }
                }
            }
    }
}

/// The open notebooks' layer of the window, over the library.
///
/// A notebook opens out of the cover that was tapped: the editor, laid out
/// at its full size from the start, is drawn scaled into the cover's frame
/// and clipped to its corners, and grows to fill the window; going back,
/// it shrinks into the cover where the cover now is. The editor is placed
/// by transforms alone, so the canvas is laid out once and never at an
/// in-between size, and every value is a built-in modifier SwiftUI
/// interpolates, so no code of the app runs per frame.
///
/// The notebook rises only once its page is drawn. Until then it is laid
/// out invisible, so the canvas loads at its real size, and the cover stays
/// where it is: a cover that grew into a blank page and then filled in
/// would be a placeholder that pops. A notebook whose page takes longer
/// than `arrivalLimit` rises anyway, so nothing waits on a slow page.
///
/// Switching between open notebooks lays the one asked for under the one
/// leaving, and once its page is drawn the one leaving goes at once: no
/// fade, because the page is what the person is waiting for (the
/// maintainer, 2026-12-18; `Docs/Design/Feel.md`, *Motion*). Nothing shows
/// between the two pages, and two panes of glass never blend.
struct EditorStage: View {
    /// The window's safe area, read by the root where nothing moves.
    let safeArea: EdgeInsets

    @Environment(Workspace.self) private var workspace
    @Environment(NotebookHero.self) private var hero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.macaron) private var theme
    @Environment(\.windowSafeTop) private var safeTop

    /// The notebook on screen. It stays through the way back to the
    /// library and leaves when it has landed, so it is not the workspace's
    /// active tab, which is nil the moment the library is asked for.
    @State private var front: Workspace.Tab?
    /// The notebook coming in, laid out invisible while its page loads.
    @State private var arriving: Workspace.Tab?
    /// Whether the notebook on screen fills the window, or sits in its cover.
    @State private var isOpen = false
    /// The cover the notebook rose out of or is going back into; nil when
    /// it is not on screen, and the notebook grows out of the middle.
    @State private var cover: CoverFrame?
    /// Whether the cover's picture is laid over the notebook: from the
    /// moment it leaves its cover, or turns to go back, until it is open.
    @State private var isPictureShown = false
    /// Whether the notebook back in its cover is fading off it.
    @State private var hasLanded = false
    @State private var arrival: Task<Void, Never>?

    /// How long a notebook's page may take before it rises without it: a
    /// quarter of a second, about what a finger's press takes to read as
    /// one, so a slow page costs the person no more than that before the
    /// notebook is on its way (`Docs/Design/Feel.md`, *Motion*). It was 600
    /// milliseconds, which with the flight made a heavy notebook a second.
    private static let arrivalLimit: Duration = .milliseconds(250)

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            ZStack {
                ForEach(stack) { tab in
                    let isArriving = tab.id == arriving?.id
                    let isLive = tab.id == live?.id
                    StagedNotebook(
                        tab: tab,
                        workspace: workspace,
                        theme: theme,
                        isChromeShown: isOpen,
                        safeArea: safeArea,
                        safeTop: safeTop
                    )
                    // Closed and opened again while it was still on its way
                    // back, it is another editor, with a canvas of its own.
                    .id(ObjectIdentifier(tab.editor))
                    .opacity(isArriving ? 0 : 1)
                    // Stated, not left to the order of the stack: an editor
                    // added under another is otherwise drawn over it.
                    .zIndex(isArriving ? 0 : 1)
                    .allowsHitTesting(isLive)
                    .accessibilityHidden(!isLive)
                    // Every fade here is a state of its own, and an editor
                    // comes and goes at once: one left behind by a removal
                    // still animating would be a notebook drawn over another.
                    .transition(.identity)
                }
            }
            // Fixed, so the stage keeps its size and its middle while the
            // last notebook fades off its cover: an emptied stack has none.
            .frame(width: bounds.width, height: bounds.height)
            .modifier(HeroZoom(
                isOpen: isOpen, cover: cover, picture: isPictureShown ? hero.trackedPicture : nil,
                isLocked: isPictureShown && front.map { !workspace.library.locks.mayShow($0.id) } == true,
                page: bounds.isEmpty ? nil : front?.editor.pageAtFit(in: bounds.size),
                bounds: bounds, reduced: reduceMotion
            ))
            // Faded as one picture: each layer on its own let the ground
            // between the page and the cover through, and the cover paled
            // and came back as the notebook went.
            .compositingGroup()
            .opacity(hasLanded ? 0 : 1)
            .background {
                // The library dims as the notebook rises over it, and comes
                // back as it goes home. Under the open notebook it is out
                // of sight.
                theme.heroScrim
                    .opacity(isOpen && front != nil && !reduceMotion ? 1 : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .allowsHitTesting(isOpen)
            // The library stays under an open notebook, untouched; VoiceOver
            // is kept out of it by the notebook being modal.
            .accessibilityAddTraits(isOpen && front != nil ? .isModal : [])
            .overlay {
                // A notebook asked for out of the library is on its way: a
                // tap meanwhile must not land on the library behind it. The
                // library itself is left alone, as changing anything on it
                // costs the whole tree an update.
                if front == nil, arriving != nil {
                    Color.clear.contentShape(.rect)
                }
            }
            // With no notebook up, the stage is nothing VoiceOver should
            // find: an empty layer the size of the window.
            .accessibilityHidden(front == nil)
            .onChange(of: isReady) { _, ready in
                if ready, let arriving { reveal(arriving, in: bounds) }
            }
            .onChange(of: workspace.activeTabID, initial: true) { _, id in route(to: id, in: bounds) }
            .onChange(of: front?.id, initial: true) { _, id in workspace.staged = id }
            // Renamed or moved while it is on screen: its cover is the one at
            // its new place.
            .onChange(of: workspace.activeTab?.path) { _, path in
                if let path, workspace.activeTabID == front?.id { hero.follow(path) }
            }
        }
    }

    /// The notebook that takes touches: the one on screen.
    private var live: Workspace.Tab? { front }

    /// The notebook coming in under the one on screen, which stays on top
    /// until it goes.
    private var stack: [Workspace.Tab] {
        var tabs: [Workspace.Tab] = []
        if let arriving, arriving.id != front?.id { tabs.append(arriving) }
        if let front { tabs.append(front) }
        // By the name each has now: one can be renamed while it is open.
        return tabs.map { tab in workspace.tabs.first { $0.id == tab.id } ?? tab }
    }

    /// Whether the arriving notebook's page is in its canvas, as the editor
    /// mirrors it: the current page has left `.loading`, with its content or
    /// with the refusal that stands for it.
    private var isReady: Bool {
        guard let arriving else { return false }
        // Locked, there is no page to wait for.
        guard workspace.library.locks.isOpen(arriving.id) else { return true }
        return arriving.editor.isPageDrawn
    }

    private var travelling: Animation { MacaronCurve.motion(MacaronCurve.flight, reduced: reduceMotion) }

    // MARK: Routing

    private func route(to id: NotebookID?, in bounds: CGRect) {
        let tab = id.flatMap { id in workspace.tabs.first { $0.id == id } }
        // A notebook closed while it was on screen, as a discarded one is,
        // has no canvas left to show: it goes at once, and what follows
        // comes in as if from the library, itself among them.
        if let shown = front, !workspace.tabs.contains(where: { $0.editor === shown.editor }) {
            settleClosed()
        }
        switch (front, tab) {
        case (nil, nil):
            arrival?.cancel()
            arriving = nil
        case (_, let tab?) where tab.id == front?.id:
            // The notebook on screen was asked for again: one going back to
            // the library turns round from wherever it has got to, and one
            // still loading to take its place is dropped.
            arrival?.cancel()
            arriving = nil
            hero.follow(tab.path)
            open()
        case (_, let tab?):
            arrive(tab, in: bounds)
        case (.some, nil):
            close(in: bounds)
        }
    }

    /// Lays `tab` out invisible, and brings it in once its page is drawn.
    private func arrive(_ tab: Workspace.Tab, in bounds: CGRect) {
        arrival?.cancel()
        // A notebook asked for while another is still going back to the
        // library takes the library's place: the one going back is put
        // down where it is going.
        if front != nil, !isOpen {
            settleClosed()
        }
        if front == nil { hero.follow(tab.path) }
        arriving = tab
        arrival = Task {
            try? await Task.sleep(for: Self.arrivalLimit)
            guard !Task.isCancelled, arriving?.id == tab.id else { return }
            reveal(tab, in: bounds)
        }
    }

    /// The page is in the canvas: one more frame for the canvas to draw
    /// it, and the notebook comes in.
    private func reveal(_ tab: Workspace.Tab, in bounds: CGRect) {
        arrival?.cancel()
        arrival = Task {
            try? await Task.sleep(for: .milliseconds(34))
            guard !Task.isCancelled, arriving?.id == tab.id else { return }
            if front == nil {
                rise(tab, in: bounds)
            } else {
                // In the place of the one on screen, at once: its page is
                // drawn, and a fade would only make it wait.
                hero.follow(tab.path)
                withTransaction(Transaction(animation: nil)) {
                    front = tab
                    arriving = nil
                }
            }
        }
    }

    /// Out of the cover, or out of the middle of the window when the cover
    /// is not on screen.
    private func rise(_ tab: Workspace.Tab, in bounds: CGRect) {
        withTransaction(Transaction(animation: nil)) {
            cover = hero.visibleFrame(in: bounds)
            isPictureShown = true
            hero.lifted = cover == nil ? nil : hero.tracked
            front = tab
            arriving = nil
            isOpen = false
            hasLanded = false
        }
        open()
    }

    private func open() {
        withAnimation(travelling) {
            isOpen = true
            hasLanded = false
        } completion: {
            // Out of sight once open, and gone, so nothing is laid over
            // the page while it is written on.
            if isOpen { isPictureShown = false }
        }
    }

    /// Back into the cover, wherever it is now.
    private func close(in bounds: CGRect) {
        arrival?.cancel()
        arriving = nil
        withTransaction(Transaction(animation: nil)) {
            // Read now: the library may have moved under the notebook, and
            // a cover that is no longer on screen is no place to land.
            if isOpen {
                cover = hero.visibleFrame(in: bounds)
                isPictureShown = true
                hero.lifted = cover == nil ? nil : hero.tracked
            }
        }
        withAnimation(travelling) {
            isOpen = false
        } completion: {
            guard !isOpen, workspace.activeTabID == nil else { return }
            // The cover is shown under the notebook, which then fades off
            // it: the live page and the cover's picture of it meet in place.
            // Two frames before, on its own: shown in the same update it takes
            // the fade's animation, and comes up as the notebook goes.
            hero.lifted = nil
            arrival = Task {
                try? await Task.sleep(for: .milliseconds(34))
                guard !Task.isCancelled, !isOpen, workspace.activeTabID == nil else { return }
                land()
            }
        }
    }

    private func land() {
        withAnimation(MacaronCurve.motion(MacaronCurve.fadeOut, reduced: reduceMotion)) {
            hasLanded = true
        } completion: {
            guard hasLanded, !isOpen, workspace.activeTabID == nil else { return }
            settleClosed()
        }
    }

    /// The notebook going back is put down at once, and the cover it landed
    /// in is let go with it.
    ///
    /// The cover goes too because the card drawn behind a flying notebook,
    /// its ground, edge and shadow, is placed by it: with the stage empty
    /// and the cover kept, that card stayed in the window at the cover's
    /// last frame, a grey box over Home that a scroll or another section
    /// left where it was (the maintainer, 2026-12-18).
    private func settleClosed() {
        withTransaction(Transaction(animation: nil)) {
            front = nil
            cover = nil
            isPictureShown = false
            hero.lifted = nil
            isOpen = false
            hasLanded = false
        }
    }
}

extension EditorViewModel {
    /// Whether the page being read is in the canvas: it has left `.loading`,
    /// with its content or with the refusal that stands for it.
    fileprivate var isPageDrawn: Bool { navigatorPages.first(where: \.isCurrent).map { !$0.isLoading } ?? false }
}

/// One open notebook on the stage, or what lies over it while it is locked.
///
/// Locked, the editor is not merely covered: once the cover is all there the
/// editor is taken down, and with it every panel, every word VoiceOver could
/// read and the keyboard; it stays only under a sheet that is kept for what is
/// half made in it, all of it behind the veil (`LockVeil`). Opened, it is put up again under the cover, which
/// goes only once the page is drawn. The page is never on the screen between.
struct StagedNotebook: View {
    let tab: Workspace.Tab
    let workspace: Workspace
    let theme: Theme
    let isChromeShown: Bool
    let safeArea: EdgeInsets
    let safeTop: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isHosted: Bool
    @State private var isCovered: Bool
    @State private var uncovering: Task<Void, Never>?

    /// As long as the cover waits for a slow page.
    private static let drawingLimit = 40

    init(tab: Workspace.Tab, workspace: Workspace, theme: Theme, isChromeShown: Bool, safeArea: EdgeInsets, safeTop: CGFloat) {
        self.tab = tab
        self.workspace = workspace
        self.theme = theme
        self.isChromeShown = isChromeShown
        self.safeArea = safeArea
        self.safeTop = safeTop
        let isOpen = workspace.library.locks.isOpen(tab.id)
        _isHosted = State(initialValue: isOpen)
        _isCovered = State(initialValue: !isOpen)
    }

    private struct Standing: Equatable {
        let isInFront: Bool, isShut: Bool
    }

    private var standing: Standing {
        Standing(isInFront: workspace.activeTabID == tab.id, isShut: !workspace.library.locks.isOpen(tab.id))
    }

    var body: some View {
        let isShut = standing.isShut
        ZStack {
            if isHosted {
                EditorHost(
                    editor: tab.editor, workspace: workspace, theme: theme, isChromeShown: isChromeShown, safeArea: safeArea, safeTop: safeTop
                )
                .allowsHitTesting(!isShut)
                .accessibilityHidden(isShut || isCovered)
                .transition(.identity)
            }
            if isCovered {
                LockScreen(notebook: tab.id, name: tab.name, safeArea: safeArea, safeTop: safeTop, isOut: isChromeShown) { workspace.showLibrary() }
                    .environment(workspace)
                    .environment(\.macaron, theme)
                    // Going, it takes no more touches: the page has them.
                    .allowsHitTesting(isShut)
                    .zIndex(1)
                    .transition(.opacity)
            }
        }
        .onChange(of: standing) { settle($0, $1) }
    }

    private func settle(_ old: Standing, _ new: Standing) {
        // One on its way out keeps what it shows: its owner has just been in
        // it, and it is gone before a cover could be there.
        guard new.isInFront else { return }
        uncovering?.cancel()
        guard !new.isShut else {
            guard old.isInFront, !old.isShut, UIApplication.shared.applicationState == .active else {
                return withTransaction(Transaction(animation: nil)) {
                    isCovered = true
                    isHosted = workspace.isVeiled
                }
            }
            withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) {
                isCovered = true
            } completion: {
                if isCovered, standing.isShut, !workspace.isVeiled { isHosted = false }
            }
            return
        }
        isHosted = true
        guard isCovered else { return }
        uncovering = Task {
            for _ in 0..<Self.drawingLimit where !tab.editor.isPageDrawn {
                try? await Task.sleep(for: .milliseconds(25))
            }
            // One more frame, for the canvas to draw it.
            try? await Task.sleep(for: .milliseconds(34))
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) { isCovered = false }
        }
    }
}

/// One editor, in a hosting controller of its own that keeps no safe area.
///
/// The editor is carried in and out by transforms, and UIKit measures a
/// view's safe area where the view is drawn: hosted in the window's own
/// SwiftUI, the canvas, which runs to every edge, grew and shrank by the
/// status bar and the home indicator at every frame of the flight, and was
/// laid out again each time. This controller keeps no container safe area,
/// so the editor is laid out once, at the window's size, with the insets the
/// stage measured where nothing moves.
private struct EditorHost: UIViewControllerRepresentable {
    let editor: EditorViewModel
    let workspace: Workspace
    let theme: Theme
    let isChromeShown: Bool
    let safeArea: EdgeInsets
    let safeTop: CGFloat

    func makeUIViewController(context: Context) -> UIHostingController<AnyView> {
        let controller = UIHostingController(rootView: root)
        // No region at all, the keyboard's included: the keyboard never
        // resizes the editor (`Docs/Design/Feel.md`, *The page and the
        // chrome*). With its region kept, every field that took the keyboard
        // shrank the canvas and pushed the chrome up with it. What needs the
        // keyboard rises above it on its own: the Ask pane reads where it is
        // (`KeyboardReader`), and the canvas insets a text box's page itself.
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<AnyView>, context: Context) {
        controller.rootView = root
    }

    /// What the window's SwiftUI would have handed down, handed down by hand:
    /// a hosting controller is a new root, and inherits no environment.
    private var root: AnyView {
        AnyView(
            EditorView(editor: editor)
                .environment(workspace)
                .environment(\.macaron, theme)
                .environment(\.isEditorChromeShown, isChromeShown)
                .environment(\.editorSafeArea, safeArea)
                .environment(\.windowSafeTop, safeTop)
        )
    }
}

/// Places the stage: in the window when open, in the cover when not.
///
/// Closed, the editor is scaled until it fills the cover's frame, the part
/// of it the cover shows is laid over the cover, and everything else is
/// clipped away with the cover's corners. With no cover to come from, the
/// editor waits smaller than the window (`Motion.fadeScale`), faded out.
/// Under Reduce Motion it only fades.
///
/// The cover's own picture is laid over the editor, as the cover draws it,
/// and shows more the nearer the notebook is to the cover: all of it in
/// the cover, none of it open. The editor shows its page where the page
/// sits in the window, below the top of the window and as far into the
/// page as it was read, and the cover shows the page edge to edge, so a
/// notebook that landed showing the editor jumped to the cover as it faded
/// (the maintainer, 2026-12-20: "the thumbnail doesn't line up
/// correctly"). Landing on its own picture, it is the cover.
///
/// What is laid over the cover is the page, where the editor fits it, and
/// not the window: the window's middle, cut to the cover's shape, took in
/// the top of the window over the page, so the page came down into the
/// cover smaller than it and lower, and its picture over it showed twice.
struct HeroZoom: ViewModifier {
    let isOpen: Bool
    let cover: CoverFrame?
    let picture: CGImage?
    /// Whether what it lands on is a locked notebook's cover, which has no
    /// picture and takes the place of any there was.
    var isLocked = false
    /// The page's place in the editor at its fit; nil for the window.
    let page: CGRect?
    let bounds: CGRect
    /// How far the stage draws past `bounds` when open. The editor's ends at
    /// the window; a listing's runs on under the bars.
    var bleed = EdgeInsets()
    let reduced: Bool

    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        let place = placement(isOpen: isOpen)
        let card = RoundedRectangle(cornerRadius: place.radius, style: .continuous)
        content
            .overlay {
                if picture != nil || isLocked, let cover {
                    // Filled into the part of the editor laid over the
                    // cover, from the part of the page the cover shows, as
                    // the cover fills itself. That part all the way, not
                    // the part showing, which is the whole window when
                    // open: the picture stays on the page it pictures.
                    let landing = placement(isOpen: false)
                    Color.clear
                        .frame(width: landing.window.width, height: landing.window.height)
                        .overlay(alignment: cover.anchor == .top ? .top : .center) {
                            if isLocked {
                                LockedCover()
                            } else if let picture {
                                Image(decorative: picture, scale: 1)
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                        .clipped()
                        .offset(landing.windowOffset)
                        .opacity(isOpen ? 0 : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .mask {
                card
                    .frame(width: place.window.width, height: place.window.height)
                    .offset(place.windowOffset)
            }
            // The card's edge and its shadow while it flies, both fading as
            // it fills the window, where they would be off its edges. Drawn
            // at the editor's size and scaled with it, so each is divided
            // by the scale to be its own size on the screen.
            .background {
                card
                    .fill(theme.ground.color)
                    .shadow(color: theme.heroShadow, radius: 14 / place.scale, x: 0, y: 6 / place.scale)
                    .frame(width: place.window.width, height: place.window.height)
                    .offset(place.windowOffset)
                    .opacity(isOpen ? 0 : 1)
            }
            .overlay {
                card
                    .strokeBorder(theme.glassEdge, lineWidth: 1 / place.scale)
                    .frame(width: place.window.width, height: place.window.height)
                    .offset(place.windowOffset)
                    .opacity(isOpen ? 0 : 1)
                    .allowsHitTesting(false)
            }
            // Visual effects, not geometry effects: a scale or an offset in
            // layout moves the editor against the window's safe area, and the
            // canvas, which runs to every edge, would be laid out again at
            // every frame of the flight. These change only what is drawn.
            .visualEffect { content, _ in
                content
                    .scaleEffect(place.scale)
                    .offset(place.offset)
            }
            .opacity(place.opacity)
    }

    private struct Placement: Sendable {
        var scale: CGFloat = 1
        var offset: CGSize = .zero
        /// The part of the editor that shows, in the editor's own size.
        var window: CGSize
        var windowOffset: CGSize = .zero
        var radius: CGFloat = 0
        var opacity: Double = 1
    }

    private func placement(isOpen: Bool) -> Placement {
        var open = Placement(window: CGSize(
            width: bounds.width + bleed.leading + bleed.trailing, height: bounds.height + bleed.top + bleed.bottom
        ))
        open.windowOffset = CGSize(width: (bleed.trailing - bleed.leading) / 2, height: (bleed.bottom - bleed.top) / 2)
        guard !isOpen, bounds.width > 0, bounds.height > 0 else { return open }
        if reduced || cover == nil {
            open.opacity = 0
            open.scale = reduced ? 1 : Motion.fadeScale
        }
        guard !reduced, let cover else { return open }

        let rect = cover.rect
        let source = page.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? bounds
        // Filled, not fitted: the cover is a crop of the page, and the
        // editor is drawn as large as it must be for the crop to cover it.
        let scale = max(rect.width / source.width, rect.height / source.height)
        let window = CGSize(width: rect.width / scale, height: rect.height / scale)
        // The window's centre in the editor, where the cover's part of the
        // page is: the middle, or the top for a cover cut from the top.
        let centre = CGPoint(
            x: source.minX + window.width / 2 + (source.width - window.width) * cover.anchor.x,
            y: source.minY + window.height / 2 + (source.height - window.height) * cover.anchor.y
        )
        let fromMiddle = CGSize(width: centre.x - bounds.midX, height: centre.y - bounds.midY)
        // Scaled about the middle, the window's centre lands at
        // middle + scale × fromMiddle; it has to land on the cover's.
        let offset = CGSize(
            width: rect.midX - (bounds.midX + scale * fromMiddle.width),
            height: rect.midY - (bounds.midY + scale * fromMiddle.height)
        )
        return Placement(
            scale: scale, offset: offset, window: window, windowOffset: fromMiddle,
            radius: cover.radius / scale
        )
    }
}

extension EnvironmentValues {
    /// Whether the editor's chrome is out: not while the notebook is still
    /// in its cover, where a toolbar the size of a stamp would be noise.
    @Entry var isEditorChromeShown = true
    /// The window's safe area as the stage measures it, outside the
    /// transforms that carry the editor in and out. Read from the editor
    /// itself it would follow the editor as it moves.
    @Entry var editorSafeArea = EdgeInsets()
}
