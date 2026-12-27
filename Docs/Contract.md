# The contract

The rules in force. This file carries no history and keeps nothing for
reference. Where the code disagrees with this file, the code is wrong.

**Every rule here is the maintainer's decision.** Any agent may draft or
change a rule, in a `docs(contract):` commit of its own that cites the
decision behind it, and a design law in `Docs/Design/Macaron.md` the same
way. Committing a rule does not put it in force; the push to `main` does,
and that push is the approval: there are no pull requests (decided R2-01,
M6, R2-02).

**Invalid states fail loud.** When this contract says something must not
happen, the code calls `TNPrecondition` and the app traps. Nothing is
clamped, adapted, corrected, or replaced with a default unless a rule below
says so by name.

**Burn things down with permission, until the first install outside
the maintainer's own iPad.** Until then a file's shape may change under the
version number it already has, as long as a library written in the old
shape still opens with everything in it (*The maintainer's own library is
no longer one to burn*). The one shape
change that permission does not cover is a new layer or paper kind,
which bumps the version even now (*Kinds are closed on disk*). The
permission ends at the first install on any other device, and it does
not come back.
From then on every format change bumps the version and lands with the
step that carries a space from the old version to the new one, so an
older library opens by migration and only a newer one is refused
(decided R2, F1).

**The maintainer's own library is no longer one to burn.** There are real
notes in it, so from version 2 on no format change deletes a library: a bump
lands with its step even while the permission above holds, and a shape that
changes under its number still reads what was written before it, as an
optional key does (the maintainer, 2026-12-22).

Cite rules by name, not number. A change to a rule edits this file, in a
commit of its own whose subject starts with `docs(contract):`.

---

## Vocabulary

A **library** is a tree of folders and **notebooks** under one root, held
in one **space** (*Durable form*). A notebook is ordered **pages**. A page has **paper**, a stack
of **layers**, and **ink**. Ink is a page's **strokes**, in page
coordinates, oldest first. It is not a layer. A layer lies beneath all of
it until it is brought to the front, and then above the strokes older than
that and beneath the ones since (*Layers and ink share one order*). A
stroke may be **held** by what it was written on, a sticky note or a cell of a
table, and goes wherever that goes (*A sticky note holds what is written on it*,
*A table holds what is in its cells*). A page may be in several **plies**,
one over another, each a stack of layers and ink of its own: what a person
knows as the page's Layers (*A page can be in plies*). A
stroke keeps its input, never its
picture: an identity from birth, the pen and the brush version that draw
it, when it was put on the page, every real Pencil sample as whole numbers (a highlight
that landed straight keeps its first and last, *A highlight close to
straight lands straight*, and a stroke a hold made a shape keeps the
shape's own points in their place, *Draw and hold makes the shape a
stroke was meant to be*), a transform, and an erase mask in its own
coordinates. Its shape is drawn again from
those by the ink engine, `crates/tubercore`, in Rust, which every renderer
asks, so the canvas, a thumbnail and an export cannot disagree about it.
A **fill** is a stroke of its own kind: an area painted one color, whose
samples are the points of the area's outline and no Pencil's (*Paint bucket
fills what lines close*). A **composite** is the paper and every layer rendered to one
image. A **thumbnail** is a page's composite and ink rendered small. It is
derived, never saved.

A **whiteboard** is the library's other kind of document: ordered
**boards**. A board has a **ground**, blank, dotted or grid and blank until
a person picks another, and layers and ink over it, out to 65,536 points
either side of its middle, where it ends. A ground's marks are 18 points
apart, counted from the board's middle, unless the ground says how far apart
they are and which point they are counted from, as one from GoodNotes does
(*A board from GoodNotes keeps its grid*). It has no pages and no paper of its
own, though a page of a notebook can lie on one (*A page on a board is a sheet
of its paper*). Its
ink is filed in **tiles**, squares 1,024 points on an edge: a stroke's one
tile, its home, is the one its first sample is in once its transform is
applied. A tile has its top and left edges and not its bottom and right,
which are the next one's, but for the last column and row, which have the
board's own edge too. Tiles are how a board's ink is held and saved and
nothing a person sees. A board's **camera** is where it was last looked at:
the point in the middle of the screen, and the zoom (decided 2026-12-18).

Identities are separate types: `NotebookID`, `PageID`, `LayerID`,
`AssetID`, `FolderID`, `BoardID`, `TileID`. Each wraps a UUID and is
written as the uppercase UUID string. The compiler rejects one where
another is expected. Pages are referred to by identity everywhere; a
page's position is computed from the list and never stored. A whiteboard
is named by a `NotebookID`, as every document is. A `TileID` is derived
from its board and its cell and never minted, so two iPads that write in
one empty cell make one tile and their ink meets in it.

## Custody

Each piece of state has one owner, and the owner holds the value.

| Value | Owner | Where it lives |
|---|---|---|
| A page's newest ink | `Notebook` | `PageContent.ink` |
| Page order, paper, geometry and how far a page is rotated, page bookmarks, side tabs, which tags a page has, the pages in the trash, and the notebook's own page appearance when it has one | `Notebook` | `NotebookIndex` |
| A page's layer list | `Notebook` | `PageContent.layers` |
| A page's plies, what is on those not written on, and which one is | `Notebook` | `PageContent.plies`, absent for a page nobody gave any; which one is written on is in memory for as long as the notebook is open, and never saved |
| The outline of a notebook's PDFs, which of its entries are open, and the section the page being read is in | `NotebookGuide`, one per notebook | in memory while the notebook is open; read again from the PDFs, and never saved |
| Where the links in a page's PDFs are and where they go | `EditorBinding`, for the pages with content | in memory; read from the PDFs, and the runtime is told a page's through `setLinks` and keeps a copy with it |
| What is written beside a page, My notes | `Notebook` | in custody apart from `PageContent`, taken up when it is shown and let go once saved as it is put away; the canvas they are written on is told them and reports each lift |
| Undo and redo history | `Notebook` | `EditHistory` |
| The current page, and in a whiteboard the current board and each board's camera | `Notebook` | the space's view state for this device; a board's canvas holds its camera while it is up and reports it when a pan or a zoom comes to rest |
| Whether a notebook is open to read only | `Notebook` | a value of its own in the space's local table, for this device, written as it changes; `EditorViewModel` mirrors it and the runtime is told it with the tool |
| Which pages have canvases, the scroll position, where the side tabs stand and are scrolled to, the selected object | `PagedCanvasController` | in memory; rebuilt from one `setPages` and the installs that follow |
| Where the chrome covers the canvas: how far in from each edge its bars, toolbar, pages sidebar and docked Ask pane reach, and how much of that is the toolbar's | `EditorView`, measured as it lays the chrome out | in memory; the runtime is told it through `setChromeInsets` and keeps a copy for canvases built later |
| The tool in hand, the instrument held before it, the pen held last, and the text style typed with | `EditorViewModel`, per tab | in memory; the runtime is told the tool and keeps a copy for canvases built later; a canvas with a tool use open takes the new tool when the use ends |
| The eyedropper that is out: the picture it reads and where its color goes | `EditorViewModel`, per tab | in memory, until a color is used or it is put away |
| Which notebook is presented and since when, and whether there is another screen | `PresentDesk`, one for the app | in memory; each editor is told what an audience sees of it, `AudienceSetup`, and tells its runtime with the tool |
| Which of the three ways a page is presented, and whether My notes are out | `PresentDesk` | `UserDefaults`, through `PreferenceDefaults`, as one record |
| Whether the laser is in the hand, and its color | `EditorViewModel`, per tab | in memory, and only while its notebook is presented; the runtime is told it as the tool |
| Where the laser points, and the light it leaves | the page's `InkRenderer` | in memory for a little over a second |
| Whether the ruler is out | `EditorViewModel`, per tab | in memory; the runtime is told it with the tool |
| Where the ruler lies and how far it is turned | `PagedCanvasController` | in memory, and kept while the ruler is put away, so it comes back as it was left |
| Whether the zoom window is out | `EditorViewModel`, per tab | in memory; the runtime is told it with the tool |
| Where the zoom window stands on the canvas | `EditorView`, from the window's size and what is docked at its sides | in memory; the runtime is told it through `setZoomWindowPlace` |
| What a shape's card covers of the canvas, at its head or its foot | `EditorView`, measured as it lays the card out | in memory; the runtime is told it through `setCardCover` |
| Which part of which page the zoom window shows, how large its person made it, and whether it goes on by itself | `PagedCanvasController` | in memory, and kept while the window is away, so it comes back as it was left |
| What imports brought in differently, and what they refused | `ImportDifferences`, one for the library | the space's local table, for this device, written as an import ends and as a person takes something off it |
| The theme | `AppDesk`, one for the app | in memory, resolved from the choice and the system's appearance; each editor is told and tells its runtime with the tool, and the runtime is built with one, so it never lacks one, and keeps a copy for canvases built later |
| The theme choice: the system's own light and dark, or one preset | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults` |
| The pages' setting: match the app, always light, or always dark | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults` |
| The page templates last used, newest first and none twice | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; Add page shows them after the template of the page being read |
| Page scrolling: direction and page turning, and whether a pull past either end adds a page | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; each editor is told and tells its runtime |
| Draw and hold: whether a hold at a pen stroke's end makes it a shape, which shapes it may make, and how long the hold is, which the highlighter's hold and circle to select use too | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; each editor is told and tells its runtime with the tool |
| Pen gestures: the switch over them, scribble to erase and whether it takes shapes and highlights, and circle to select and which hold it answers | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; each editor is told, tells its runtime circle to select with the tool, and answers the notebook's ask for the scribble's part on every stroke that lands |
| How the editor's chrome is laid out, the top row or Classic, what the top row does with tabs it has no room for, a switcher or a strip, and whether the page number shows | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; whether the tabs fit is the top row's, measured as it lays them out, and never kept |
| How a person arranged the editor's chrome, in each layout: which controls are in which place, in what order, and which are left out | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; the order a drag in the edit mode shows before its drop is the edit mode's, and a drop writes it |
| Whether the chrome's edit mode is open | `Workspace` | in memory, for every tab in the window |
| The page appearance a tab draws in | `EditorViewModel`, per tab | in memory, resolved from the notebook's own, the pages' setting and the theme; the runtime is told it with the theme and keeps a copy for canvases built later, and the notebook is told it for the composites and thumbnails it renders |
| Tool presets, paint bucket's color, the tape's and the last sticky note's, what the last shape and the last arrow looked like, the text style last typed with, the eraser's two options, the last-used tool, each eraser's size, the lasso's shape, and the bar's three widths: a set for the pen, one for the highlighter and one for the erasers | `ToolPalette` | `UserDefaults`, through `PreferenceDefaults`, as one record; never in the space; a set nobody has changed is not in the record and is read as its seed |
| The palettes, their names and their colors, how the highlighter lays a color a person has set that for, and the colors on the toolbar | `ColorBook`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; never in the space; the palettes, or the toolbar's colors, that nobody has changed are not in the record and are read as their seed |
| What the color menu shows: its palettes or its maker, the color being made, the color being carried, whether the toolbar's are being chosen and where the last one came off, and what can be undone | `ColorMenu`, one for each window | in memory, and nothing of it is a color until it is added |
| Which palette is kept on the page, and where its box stands | `Workspace` | in memory, for every tab in the window, and none when the app opens |
| How the library is shown: which arrangement of the screen (tabs, sidebar or inspector), grid or list, the sort, the setup the last new notebook was made with, and what a double tap on New makes | `HomeOptions`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; each arrangement is a view over the one browser and keeps none of the listing, the place, the search or the selection for itself |
| What fingers do on the page besides moving it: a tap of two, a tap of three and a finger's double tap | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; each editor is told and tells its runtime |
| How Insert last wrote the date | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; a plain tap writes it that way again |
| How a board goes out: as lines, or as a picture at 150 or 300 dots an inch | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record; the export sheet opens on it and writes it |
| Lasso sensitivity, whether a dragged selection lines up with what is around it, and what a tip that touches during a squeeze writes with | `AppDesk`, one for the app | `UserDefaults` through `PreferenceDefaults` as one record. The editor tells its runtime the sensitivity, the lining up and the temporary tool for a Pencil use |
| What each of the Pencil's own gestures does: a squeeze, a double tap and the tip held still; which Pencil it is; the writing hand; and the wheel's places and options | `PencilBindings` | `UserDefaults`, through `PreferenceDefaults`, as one record; a squeeze or a double tap a kept record lacks follows the system |
| The wheel that is up: where it is, what its places hold, and which of them is pointed at | `EditorViewModel` | in memory, from the gesture that opens it until a pick, a touch beside it or a change of tool; where the tip is stays the canvas's |
| The stroke under the Pencil, an eraser pass, a lasso's line | `PageCanvasController` | until the Pencil lifts, or the use is cancelled and kept nowhere |
| The writing a selection's card is about, and how far it has been straightened | `EditorViewModel` | in memory, until the card goes; the canvas draws it there and the notebook hears of it once, when it is kept |
| The draft of a text box being edited | `PageCanvasController` | until the session ends |
| Page thumbnails | `Renderer` | in memory, keyed by `ThumbnailKey`; rebuilt from the page |
| The saved library: its space and its assets | `SpaceStore` | see Durable form |
| The library tree, trash, stars, identity index | `LibraryStore`, over `SpaceStore` | see Library |
| The library as Home last read it | `LibraryBrowser`, one for each window | in memory, whole and of one moment; every listing, count and star on Home is worked out of it (*Home shows one reading*) |
| The covers of the notebooks | `Covers`, one for the app, over `CoverStore` | at most 24 MB in memory and 64 MB among the app's caches; a cache, drawn again from the notebook when it has been saved since (*A cover is kept*) |
| Which notebooks are locked | `LibraryStore`, over `SpaceStore` | a field of the notebook's entry in the library's own scope; `NotebookLocks` holds it as last read, for every answer about what may be shown |
| Which locked notebooks are open, and since when each has been left | `NotebookLocks`, one for the app | in memory and nowhere else, so all of them are locked when the app opens |
| Who is being asked to open one, and how long an open one stays open | `LockDesk`, one for the app | the question in memory; how long, in `UserDefaults`, through `PreferenceDefaults`, as one record |
| The templates a person saved, their names and their artwork | `LibraryStore`, over `SpaceStore` | objects in the library's own scope, and `Assets/Templates/`; `AppDesk` holds the list as last read, for the views |
| The elements a person saved, their names, their order and their photos | `LibraryStore`, over `SpaceStore` | objects in the library's own scope, and `Assets/Templates/` beside the templates' artwork; `AppDesk` holds the list as last read, for the panel |
| The fonts a person added: their files, what is in them and on what terms | `FontStore`, in `TNRender` | `Application Support/Fonts/`, a folder to a font, on this iPad alone; registered with CoreText for this app as it opens |
| The fonts as the app shows them, the ones on their way in, Google's list and the previews its rows are drawn with | `FontShelf`, one per app, over `FontStore` and `GoogleFonts` | in memory; previews are bounded at 8 MB with what the system keeps for each, oldest out first, and dropped on memory pressure; each editor is told the families, and tells its runtime |
| Which notebooks are open or still opening, and which paths a rename, a move, a trash or a duplicate is in flight on | `Library` | the checkout ledger, and the set of paths in flight beside it |
| The notebooks a window has open, which of them is in front, and what is up over it | `Workspace`, one for each window | in memory; the tabs' identities and the one in front are kept with the scene as well, by the system, and opened again with it |
| The windows there are, and the background lease | `AppDesk`, one for the app | in memory; `tn.windows` says only that notebooks are being opened again, for the length of that |
| The recording being made: its sound, how long it is and what has been heard of it | `Recorder`, one for the app | a file in `Recording/` and a note in the space's local table until it is kept |
| A document's recordings, their names and transcripts | `SpaceStore` | see Durable form; `RecordingBook` holds what it last read, for the lists |
| The recording being listened to, and where in it | `RecordingPlayer`, one for the app | in memory |
| The flashcards as last read, and the sitting that goes through some: which card is asked, whether its answer is seen, and what was answered | `CardDesk`, one for the app | the cards and every answer in their notebook's scope (*Flashcards*); the sitting in memory |
| What the iPad's calendars have on the planner pages near the one being read, which day is today, and which calendars show | `CalendarDesk`, one for the app; the `Notebook` holds what its pages are drawn with (*A planner page knows its date*) | the events in memory and nowhere else; which calendars show, in `UserDefaults`, through `PreferenceDefaults`, as one record |
| Whether and when this iPad reminds the person to review | `StudyReminder` | `UserDefaults`, through `PreferenceDefaults`, as one record |
| What a new recording is transcribed as | `RecordingDesk` | `UserDefaults`, through `PreferenceDefaults` |
| Whether the Ask pane is open | `Workspace` | in memory, for every tab in the window |
| A conversation with the assistant: its turns, the answer arriving, what is typed and what is attached | `AskSession` and the tab's `AskTab`, one per tab | in memory, with the pictures it sent and the providers' own records of their answers; dropped with the tab |
| The chats that are kept: each one's words, cards, steps and sources, and the list of them | `ChatHistory`, one per app | the space's own values for this device, one per chat (*The assistant*) |
| What is remembered about the person | `MemoryBook`, one per app | the space's own values for this device, as one list (*The assistant*) |
| The words read off a page: the text a search finds it by, where each line and word is, and what kind of writing it is | `PageIndex`, over the library, for the person's search and the assistant's alike | the space's own values for this device, one per notebook; a cache, made again from the page when its revision is not the one read |
| How pages are read: the languages the person writes, and whether a notebook not changed lately waits for the charger | `AppDesk`, one for the app | `UserDefaults`, through `PreferenceDefaults`, as one record |
| The library's tasks as Home lists them, which of them are shown, and a tick not on its page yet | `HomeTasks`, one for the app | in memory; read off the pages, and never kept |
| What the widgets show, and the pictures in it | `WidgetDesk`, one for the app | the app group's container, through `GlanceStore`: one snapshot, written by the app alone and only read by the widgets |
| A tick made on a widget and not on its page yet | the widget, until the app takes it | the app group's container, through `GlanceStore`: a file for each tap, that the widget writes and the app removes |
| Which notebooks are in Spotlight and as of what, and whether any are | `SpotlightDesk`, one for the app | as of what, in a file among the app's caches, through `SpotlightLedger`, and never in the library; whether, in `UserDefaults`, through `PreferenceDefaults`, as one record |
| The library's tags: what each is called, its color, and which were deleted | `TagShelf`, one for the app | in the space, in the library's own scope; read again after each change and each merge, and every open editor is told |
| What the library's search is looking for and has found | `LibrarySearch`, one for each window | in memory, until the field is emptied |
| What Find is looking for in the open notebook, what it found, and the place it is at | `NotebookFind`, one for each window | in memory; put away with its notebook |
| The mark over a place a search went to | `PageCanvasController` | in memory, until it fades or the first touch; never in a layer, a save, an export or the undo history |
| What the assistant is asked with, how far it may look, what it may do and which notebooks it never reads, and whether the Ask pane docks or floats | `AskPreferences` | `UserDefaults`, through `PreferenceDefaults`, as one record |
| How the screen draws the assistant's notes: shown, dimmed or hidden | `Notebook.noteOpacity`, one per tab | in memory; every tab opens with them shown |
| Which strips of tape are lifted | `Notebook`, for the page they are on | in memory until the notebook closes, so every strip is down when it opens; never saved, and in no undo entry (*Tape hides what is under it until it is tapped*) |
| A provider's API key | `Keychain`, in `TNAssistant` | the iPad's keychain, readable while it is unlocked and on this device only; never a preference, a log or the space |
| A ChatGPT sign-in: this install's host ID, and for each issued client ID its account, tokens, granted scopes and expiry | `ChatGPTPlan`, in `TNAssistant`, through `Keychain` | the iPad's keychain, one record per issued client ID, as a key is kept; never a file, a preference, a log or the space |

**A board is held as a page with no edges.** To the notebook, the seam, the
canvas and the undo stack a board is one page, named by a `PageID` with the
`BoardID`'s own UUID (`BoardID.page`), whose geometry is the board's whole
extent, with its origin in the middle (`PageGeometry.board`). So the pen,
the erasers, the lasso, undo, copy and paste, layers and a stroke's custody
are one code for both, proved once. Only the store knows tiles: it files
the board's ink by them at a save, and writes the ones that changed. What
only a page has, a size, a paper to change, a rotation, a bookmark, a
number, a place in the trash, a boundary to pull past, a board has not: the
notebook's calls for them trap on a whiteboard and the app offers none of
them there. The reason is the ink: a second notebook, seam and canvas for
boards would be a second place for a stroke to be lost
(the longer way is one key a tile; it is what a window of tiles would need,
and nothing before it does).

**The notebook holds the ink.** When a tool use changes the ink, and again
when a canvas is torn down, the canvas sends the page's whole `Ink` to the
notebook. From
then on the notebook's copy is the real one; the canvas keeps a working
copy that the notebook can overwrite, for example on undo. 

The notebook
never fetches ink from a canvas, and unsaved ink is never held only by a
view. A canvas that sends ink for a page the notebook holds in any state
but ready is a bug, and the app traps, the final ink at retire included.
The one report let fall is final ink for a page the notebook has already
deleted: the page went first, and its ink went with it (decided I2, card
09 C1). A page in the trash is still held, and takes its final ink.

**The canvas is told, never asks.** `TNCanvas` receives commands through
`CanvasSurface` and sends reports through `CanvasReporting`. It knows
nothing about notebooks, files, or rendering; it knows only the list of
pages it was last given, and the tool, the theme and the page appearance
it was last told. When
it needs something, such as a new page at the end or a layer moved, it
reports the event, and the answer comes back as a command in the same pass
of the main loop. Beside what it is told, it asks the system's pasteboard
one thing, which kinds it holds, and only for the edit menu (*The edit
menu*). `EditorBinding` is the only type that uses both
protocols. The tool picker is the app's, and `PageCanvasController.tool`
is written by `apply(tool:)` alone; the compiler holds it, because the
property is `private(set)`.

**The Pencil's own gestures are the editor's, never the canvas's.** A
squeeze or a double tap on the Pencil reaches the app from the system, and
a tip held still reaches it from the canvas (*A tip held still is a gesture
only where it landed*). The app reads the
gesture's binding from `PencilBindings` and the action the system's
Settings name for that gesture, and tells the editor both.
`EditorViewModel` resolves the
binding against the tool in hand, in one pure function, and acts through
the intentions the bar uses: a tool, a colour, a width, an undo or a redo,
a panel asked for, which the view showing it opens or closes, or the
wheel. The runtime hears a tool as it hears one from the bar, and nothing
in `TNCanvas` knows what a gesture is bound to. A binding names a tool by its kind
and an eraser by its mode, never by a preset, so a pen taken up by a
gesture writes as the palette last held it, and a kind of the pen is the
pen with that kind's nib (*The pen is one tool in three kinds*). A fixed pair stays the pair:
from its first tool to its second, and from any other tool to its first,
so a lasso between two gestures is never one of the pair. The tool held
before is the instrument held before: a colour, a width or another of
the eraser's three modes is the same tool. Following the system is a binding like any
other. Until the person changes them, a squeeze opens the wheel and a
double tap goes to the eraser and back; a record kept from before that
follows the system for each of the two it does not name, as it did then. A
preferred action this build has no case for does nothing, as the system's
own "ignore" does, because it is an iPadOS newer than the build and not a
state the build made. The reason is the maintainer's: an app whose
gesture could only switch to the eraser or to the last tool sent a pen
and eraser hand to the lasso after every selection, and every binding
here is the person's to choose (decided 2026-12-17, the chrome review).

**A tip that touches during a squeeze can write once with another tool.**
With a pen in hand the editor arms the tool the person chose, a lasso of
either shape, the highlighter or the eraser, when a Pencil Pro squeeze
starts. The runtime uses it once, when the tip touches the page. Release or
cancellation disarms it. A use already started continues until the tip
lifts or its touch is canceled. The tool in the bar stays the pen. A
squeeze used this way does not also run its release binding. A squeeze
released before contact still runs that binding. Each squeeze arms the tool
at most once and has one release outcome.

**The wheel is the editor's, drawn by the app, and aimed by the canvas.** It
puts a tool, a color or a width in the hand where the writing is. Six places
stand round the tip in directions that never change, away from the barrel by
the writing hand, and past them the colors and widths of the place pointed
at. The editor says what each place holds, from the same list of tools the
bindings use, and every pick is the call the bars make. The canvas is told
where the places are, `WheelRing`, and says when another is pointed at and
which is picked: a hover or a touch moves nothing in the app until that
changes. The app draws what the editor holds and is told no position.

A squeeze or a held tip opens it, and it is not seen at first: a lean is a
direction, picked as the squeeze or the tip lets go, and a pause shows it.
Let go without a lean, it stays up. The same gesture again opens another where
the tip is by then, and the one that stood gives way without a word to the
editor, which holds the new one already (the maintainer, 2026-12-26: it
couldn't be opened twice in a row). A touch on a place then picks it. Any
other touch of the Pencil is the page's: the wheel goes and the stroke is
kept from its first point, and so is one that lands where the tip was, even
where a wheel that has stepped in from an edge lies over it. A finger that
taps or drags beside it puts it away, and the side of a hand does not.
`WheelRing` and `WheelLean` decide all of it, as plain values. It does not
open while a tool use is under way, except the one the held tip gives up,
and it goes when the tool changes by any other way, the canvas changes
size, or the canvas or the app leaves the screen.

**A tip held still is a gesture only where it landed.** The Pencil that
stays within 4 points of where it touched for 0.35 seconds has made one, if
the person has given it something to do. What it began is taken back, the
dot or what an eraser took, as a canceled touch is, and the rest of that
touch draws nothing. `TipHold` decides it, once per touch: a tip that has
moved is writing for as long as it is down, so no rest in the middle of a
stroke or at its end is one, which is draw and hold's. Nor is a rest on a
loop that circle to select is turning, or one that a selection's frame or an
open text box has. No stroke waits for it. It is off until the person says
which Pencil they have, and then opens the wheel for a Pencil with no
squeeze, since a rest before writing cannot be told from one meant.

**No dirty flag.** A page is dirty when its edit counter is ahead of its
saved counter (`editSeq > savedSeq`); the index likewise (`indexSeq >
savedIndexSeq`). Nothing sets or clears a flag. Turning a page is not an
edit. Loading ink into a canvas is not an edit.

**SwiftUI draws state and sends requests.** No view stores ink,
a pan offset, a zoom level, or a Pencil sample. `Notebook` exposes five
properties for views to read: `pageCount`, `currentPageID`,
`dirtyPageCount`, `lastSaveError`, `isClosed`. All other state is
`@ObservationIgnored`, so a stroke never causes a view to re-render.

**A preference is one value under one key, written whole and read whole
or not at all.** The tools' record, the colors, the library's view options, the
theme choice, the pages' setting, the Pencil's bindings, the assistant's
record, the editor's chrome and how it is arranged, draw and hold,
pen gestures, page scrolling, background removal, lasso options, the templates last used, how a board is exported, what a recording is transcribed as, how Insert writes the date, what fingers do on the page, how pages are read, when to be reminded to review, which of the iPad's calendars show, how long a locked notebook stays open, how a page is presented, whether the library is in Spotlight, whether the windows' notebooks are being opened again, and what a backup is connected to are the preferences, under `tn.toolPalette`, `tn.colors`,
`tn.libraryView`, `tn.theme`, `tn.pages`, `tn.pencil`, `tn.assistant`,
`tn.editorChrome`, `tn.editorArrangement`, `tn.drawAndHold`,
`tn.penGestures`, `tn.scrolling`, `tn.backgroundRemoval`, `tn.lasso`, `tn.templates`, `tn.export`, `tn.recording`, `tn.dateStamp`, `tn.fingerGestures`, `tn.reading`, `tn.reminder`, `tn.calendars`, `tn.lock`, `tn.present`, `tn.spotlight`, `tn.windows`, and `tn.cloud`, and
`PreferenceDefaults`, in the app, is the one writer of `UserDefaults`:
each is one `Codable` value, encoded as a property list under its own
key, and its owner in the table above holds it. `ContractStructureTests`
holds the app to those keys, each built once. A change writes the whole value once: the palette holds
its record and saves it when the record changes, so a tool taken is one
write, not one per field. A read is the record's own synthesized decoder,
with nothing hand-written beside it: a key it needs that is missing, a
value that does not decode, a theme choice naming a preset this build
has no row for, or a palette record that decodes but holds a pen preset
the ink engine cannot draw, an eraser size no sweep can take, or a set of
the bar's widths that is not three sizes inside its range, or a toolbar of
more colors than it has room for, or a palette that holds a color twice, or an
arrangement that puts a control in two places, in a place its layout
does not have, or the top row's Home in the tray, is a
preference this build cannot read, and the whole of it is replaced by its
built-in default, which is the built-in palette, the built-in view, the
system's own light and dark, pages that match the app, every gesture
following the system, Opus asked with the pane docked, the top row
with the switcher, the chrome as the design draws it, draw and hold
on at half a second, pen gestures on with scribble to erase and
circle to select, a scribble taking writing only, horizontal page
scrolling that snaps to a page, or no template used yet. A model this
build does not offer is a value that does not decode. The
palette asks the engine of every preset as it opens, because a pen the
engine cannot draw traps at the first stroke and a size of nothing traps
at the first erase, and a record only a hand or another build could have
written is no reason to crash. No field is filled in for a key that is
absent; a `nil` written as no key and read back as `nil` is the value,
not a fill: a set of the bar's widths nobody has set is written as no
key and read as its seed, so a record from before the widths could be
set reads as one whose widths nobody set. A decoder that filled one in would read a shape
this build never wrote (*Forbidden*), and a record half read is a palette
that disagrees with itself about which tool is in hand. A preference
carries no version and no ladder, so adding a field to a record costs
every saved record once: it reads as unreadable, and the next launch opens
on the built-in. That is a tap, and nothing more, because a preference is
never notebook or library state. The entries a saved preference may lack
are in three maps: the palette's, from ink kind to preset, the
Pencil's, from a gesture to its effect, and the arrangement's, from a
place to its run of controls (*The chrome is the person's to arrange*). A
map short of a kind this build has, of a gesture nobody bound, or of a place, or a run short of a
control, is not an unreadable record, since a map with one entry fewer is
a map, so the owner keeps every entry the map holds, gives the missing
kind its built-in preset, has the
missing gesture follow the system, and puts the missing control where the
built-in puts it, at the end of that place; choosing to follow the system
takes a gesture out of the Pencil's record. The reason is the bar's open set of tools and the SDK's open set of
gestures: a kind, a
gesture or a control joining must not reset the presets, the bindings and the arrangement a person keeps (decided R2, R3, W3, U2, and the pen and eraser
settings of 2026-12-17; thermo-app-01, format-08, ext-02, ext-03,
thermo-app-03, thermo-app-11, contract-12, docs-05). The pages' setting
is a key of its own and not a field on the theme choice, because a field
joining the choice would read every saved choice as unreadable once and
put back the theme a person picked, where a key joining costs no saved
record anything (decided 2026-12-18, the dark pages). Draw and hold is a
key of its own for the same reason: a field joining the palette's record
or the Pencil's would read the presets, or the gestures'
bindings, as unreadable once (decided 2026-12-18, the second
walkthrough). So are the colors, and the palette's record keeps the shape it
had, with the swatches and recents a build before the palettes wrote in it:
they are read once and never written, and an iPad still on that build reads
what this one saves. Pen gestures are a key of their own for that reason too,
and the palette's gesture bindings they replace are a field the palette
no longer reads, so a saved palette reads as it was (decided 2026-12-19,
the ink feedback). So is the arrangement, which as a field of the chrome's
record would have put every saved layout back on the top row (decided 18
December 2026, the second walkthrough).

**The palettes are the person's, and every tool draws from them.** A
palette is a name and any number of colors in the order they were put in.
There are as many as a person makes, and they are one set for the whole app:
the pens, the highlighter, the text tool, paint bucket, shapes, tape and a
selection's Color all offer the same ones, and no theme has a set of its own.
The toolbar's colors are one row too, of seven at most, the same whichever
tool is in hand. What each tool keeps to itself is the color it last had in
hand. A color holds its day color (*A stroke is kept once and drawn two
ways*), and each tool shows it as it would draw it, so the highlighter's row
is the pen's, paler (*A highlight is as light as any other*).

A color is on the toolbar because it was put there, and in a palette because
it was put there, and the two are apart: taking it off the toolbar leaves the
palettes as they were. A color in hand that is not on the toolbar shows at the
end of it, after a line, and goes when another is taken; carrying it into the
row keeps it. The toolbar's colors are chosen one at a time, in the color
menu, where a tap puts one on or takes it off and the next goes where the last
came off; nothing puts a whole palette there. A palette holds more than a
toolbar does, and which few of it are wanted is the person's to say (the
maintainer, 2026-12-26: "I probably only want certain colors on there"). A
palette holds a color once, and so does the toolbar. Every change is one write
of the whole record, and the last can be undone until there is another. A color
that would leave the toolbar with no palette holding it goes into one first, so
nothing a person mixed is lost by rearranging.

The seed is one palette, Everyday, of twenty colors that have names, and four
of them on the toolbar. A seed is read, never written: the first change to the
palettes writes them, the first change to the toolbar writes that, and until
then a seed retuned in a later build reaches the person. A palette somebody
deleted does not come back. The built-in pen and highlighter each hold a color
Everyday has. A theme has no part in this: its own row of colors, which seeded
the pen's swatches, is only what the app's own pictures are drawn with, and no
tool, menu or gesture reads it (the maintainer, 2026-12-24, of the twenty:
"make this the default set of colors").

A build before this one kept a run of swatches for each theme choice, one for
the pen and another for the highlighter, and the last eight colors written
with. The first launch reads them once. The pen's run of the theme in hand,
when it was changed, is the toolbar; every other run that was changed is a
palette, named for what it was; and the recents that are in none of them are
one more. Runs nobody changed are nobody's colors, and take the new seed.

The reason is the maintainer's: "sometimes I don't want to
devise completely new palettes for tools and thats whats annoying", and that a
palette "doesn't have to be in the toolbar immediately you can always add it
later". It replaces a run per tool and per theme, which made a person choose
the same blue again for the highlighter, and again after changing the theme
(decided 18 December 2026, and replaced 2026-12-24).

**A highlight is as light as any other, so the same ink reads through it.**
The highlighter lays a palette's color with its hue kept and its lightness
set, so that on white paper, after the highlighter's opacity, every highlight
is about as light as every other (0.915 in OKLab) and none is more than a
little colored (a chroma of 0.075). Writing in a color, highlighted in that
same color, keeps at least three quarters of the contrast it has on white. It
is one pure function beside the other rules of color, `highlight` in
`crates/tubercore/src/appearance.rs`, reached through `InkEngine.swift`, and a
color that is such a highlight already comes back as it went in, so one taken
from a highlight does not fade each time it is taken. It is applied once, as
the tool is made for the runtime or a selected highlight is recolored: the
stroke keeps the color it was laid in, as every stroke does, and the file
knows nothing of palettes. Highlights already on a page are never changed.

A person can set how one color highlights. That is kept beside the color,
wherever the color is, and only the highlighter reads it; Automatic is its
absence. The rule above is then theirs to break.

**A color hard to read is said once, where it is made.** While a color for
writing or typing is being mixed or edited and has less than 3:1 contrast with
the paper of the page in hand, the menu says "Hard to read on this paper" and
offers the same hue moved just far enough to reach 4.5:1, darker or lighter as
the paper asks, by one pure function, `legible` in the same file. It refuses
nothing and changes nothing by itself. Picking a color, or writing with one,
never says it, and no color in a palette is marked for it: a pale yellow is a
fair thing to keep (decided 2026-12-24).

**The eyedropper takes the color that is seen.** It is a button in the
color menu, and what it picks goes where a color picked there would have
gone: into the hand, into the color being made, or onto the selection. The runtime hands over one still picture of its pages
as they are on the glass, drawn by the canvas's own renderer, so a color is
read from ink, paper, a photo or a PDF alike and never from a selection's
frame or the bars (`CanvasPicture`). It is made when the eyedropper is asked
for and dropped when it is done; nothing is read while anyone writes.

What is under the loupe is what is said and what is copied. On a dark page
the ink kept is that color's day twin, by the rule every color picked there
follows (*A stroke is kept once and drawn two ways*), so the next line on the
page is the color that was pointed at. Kept as it was seen, it would be drawn
as its twin and match nothing. A photo is drawn the same on either page, so
nothing about it changes with this. With the highlighter in hand it is the
same color that is kept, and the highlighter lays it as it lays any.

While it is out, a finger or the Pencil moves the loupe and does nothing else
to the page, the bars are away, and it goes with the page: a page turned, a
window resized or the app left puts it away with nothing picked.

**A notebook open to read is not changed.** Read only, in the notebook's
menu, is for looking without marking: a finger or the Pencil scrolls, links
open, and a small sign over the page says so, with Edit to leave it. It is
the notebook's, on this device alone: it is kept where the current page is,
outside the log, so the notebook opens the way it was left here, is not
changed by being read, and says nothing of it to another iPad.

While it is on, nothing a person, a key, a gesture or the assistant does
changes what the notebook holds: its ink, its layers, its pages and their
order, paper, bookmarks, side tabs, tags and trash, and its recordings. Undo and redo wait
with their history as it was, and work again once it is off. The refusal is
kept in three places, each whole by itself. The canvas takes no ink, puts up
no selection and opens no text box; the editor answers no request for an
edit; and the notebook, last, refuses one that comes back with a reason and
traps on one that has none, since a request that got that far is a door
somebody left open. What reads is all there: finding, the outline, going to a
page, copying one, exporting and printing, asking, listening to a recording,
and how the pages look, light or dark, which marks nothing on them.

What was begun before it is finished or refused, never half done: an open
text box is committed as it comes on, it does not come on while the Pencil is
on a page, and an import still being read is refused when it lands. A
recording being made goes on, since it is heard and not written on a page,
and can be stopped. A change that arrives from another iPad is not this one's
edit, and is taken. The controls that have nothing to do are off the bars
while it is on, the person's own arrangement kept as it was, and a menu's
rows are dimmed.

**The pen is one tool in three kinds, and the highlighter is a tool of
its own.** The fountain, ball and brush pens are kinds of one pen: one
button on the bar, whose menu picks the kind. They
share the pen's colour, its width and the bar's three widths for it, and
each keeps its own settings. Taking up another kind, from the pen's menu
or by a gesture that names one, is the pen in hand, or the one held
last, with that kind's settings and the pen's colour and width. Paint
bucket is one more choice in the same menu, and the pen's button shows
it while it is in hand and takes it up again after another tool, as it
does a kind. It has no nib, so it is no kind of the pen: it keeps a
color of its own, because a color to
fill with is seldom the one to write in, and it takes no width. It can
be placed on the bar by itself, from the tray, when the pen's button is
the pen's alone again, and a gesture of the Pencil's can name it (the
maintainer, 2026-12-22: "it would be nice if we can have a paint bucket
tool. like the pen tool and also swap to a paint bucket tool"). Tape is a
tool of its own that waits in the tray, for whoever wants it on the bar; the
menu bar, the wheel and the Pencil's gestures have it without that. The
highlighter keeps its own colour, its own width and its own three. The
palette still keeps a preset per kind, so a record written before the
kinds shared their width reads as it was: the pen opens as the kind held
last left it, and a kind taken up from it takes its width. The reason is
the maintainer's, on the second walkthrough: "we can probably merge all
these three pens into one", and "make the stroke sizes the same for each
pen type, instead of each having its own", after a switch from the ball
pen to the brush dropped the thick width they held (decided 18 December
2026).

**The bar's widths are the person's.** Each tool that takes a width takes
one of three: the pen's set, the highlighter's, or the erasers', which
every mode shares. A tap on the width in hand, so a double tap on any,
opens that width's size in a popover off it, and the size set there is
that width's from then on, for every tool that shares the set: each
tool the palette holds on the old size moves with it, so the width it
was on is still the one held. Under a pen's or the highlighter's size is
that width's **line**, solid, dashed or dotted, set by the same rule and
shown on the width itself, so one of the three can be the dashed one and is
a tap away. A dashed line is still one stroke of what the pen did, and only
the drawing of it is cut into dashes (`crates/tubercore/src/dash.rs`): it is
erased where it has ink, read as writing without its gaps, and closes an
area for paint bucket as the line it is. The sets come as seeds: the fountain pen's
three of the engine's for the pen, the highlighter's three, and the
erasers' 30, 60 and 120 points across on the glass, a slider from 30
to 120: nothing smaller than a fingertip, and nothing larger than an
area eraser keeps up with on a dense page. A saved eraser size an
earlier build allowed under 30 comes up to 30, and the rest of the
palette stays. The maintainer's: "the maximum eraser size is extremely
tiny. 60pt is peanuts. idk in what scenario you would want an eraser
tinier than 30pt" (decided 2026-12-19). A set set back to its seed is
written as no set. The tool menus hold no size. The reason is the
maintainer's: "I don't think we need to have the size under the eraser
as well if there's already on the right. You should be able to customize
it from here, like double tap it" (decided 18 December 2026, the second
walkthrough).

**The chrome is the person's to arrange, in each layout.** Every control
on the chrome but the tabs is in one place of its layout, in an order:
the top row's are the leading capsule, before the tabs, the toolbar and
the trailing capsule; Classic's are the tool row's leading end, its
middle and its trailing end, the widths and colours that sit with the
middle when the row has room and float in the toolbar's capsule when it
has not, and the capsule under the bars. Each layout has a tray too,
which holds what is left out. Only the top row's Home must stay out of
the tray, because nothing else in that layout goes back to the library;
Classic's library is the first tab, fixed with the tab row. A divider is
not a control: one stands between two neighbours of different kinds, so
a run is divided where its kinds change, wherever a person puts them.
The edit mode, iPadOS's own kind, Control Center's and the Home
Screen's, is where the arranging is done: a finger carries a control to
another place or into the tray, and a drop writes the whole arrangement
once; a tap on one in the tray puts it back where the built-in has it;
Reset writes the built-in back, and until it closes, or something else is
moved, the same button undoes that. While it is open the canvas takes no
touch, the Pencil's included, because the chrome is all it edits, and
nothing in it reaches a notebook. The reason is the maintainer's: "let
users be able to have fun, customize, arrange things around", with undo
and redo on the left as their example (decided 18 December 2026, the
second walkthrough).

## The seam

`Modules/TNModel/Seam.swift` defines the two protocols, and
`Modules/TNEditor/EditorBinding.swift` defines `CanvasRuntime`, which
refines `CanvasSurface` with what the binding needs of the runtime itself.
This section describes all three; where they disagree, the file is wrong.

Commands, `CanvasSurface`:

- `setPages`: the whole page order, with a `StructureSeq`, and optionally
  the `ReportSeq` of the report it answers. Each page carries its
  geometry and its ground: a picture, which is drawn light in either
  appearance, or a drawn paper's color, `dark` being drawn dark in either.
- `installContent`: one page's snapshot. Either ink plus composite, or a
  placeholder with the faults that refused the page.
- `restoreInk`: ink to put back, with its `InkSeq`. An install, never
  reported back.
- `scroll(to:)`.
- `unload`: the notebook dropped this page's content in `prune()`. The
  runtime forgets its snapshot of the page, which waits as a placeholder
  until a later `installContent` gives it content again. Never sent for a
  page with a canvas; the runtime traps if it is (decided I2, card 09 C1).
- `updateComposite`: a refreshed backdrop for a live page, with the layer
  list it was rendered from, so the runtime's hit rects match the
  picture. Ink is untouched. A composite is rendered at one scale, and
  laid down at the zoom on each scroll and zoom tick, so a gesture
  renders nothing and sends nothing. While a canvas shows part of the
  page at more pixels than that, the composite comes with its detail:
  that part again at the screen's pixels (*Rendering*). A detail alone,
  answering `viewSettled`, comes as the kept composite with a new detail.
- `setLinks`: the links in the PDFs on a page the runtime has content for,
  by the PDF page they are in, so a clipping that is moved keeps its own.
  Sent once they are read, and again when they are others; it renders
  nothing, and a page is up and takes ink before they are known.
- `beginTextEditing`: the layer and its value; arrives with the composite
  that omits the layer, and the runtime raises a live text view over it.
- `endTextEditing`: arrives with the composite that has the committed
  text; the runtime takes the live view down.
- `apply`: the tool, theme, page appearance and page scrolling, as one
  `CanvasEnvironment`. The runtime acts on what changed and on nothing
  else. A changed tool goes to the canvases, each taking it when its use
  ends. A changed theme repaints the ground, every page's outline, every
  placeholder, and an open selection frame or text box, and sends no tool.
  A changed appearance repaints every page's paper and every placeholder,
  draws the kept ink and an open text box's words in the appearance's
  colours, and sends no tool either; a stroke under the Pencil keeps the
  colour it began in and lands in the new one. The composite that matches
  it is the notebook's to send (*A stroke is kept once and drawn two
  ways*). A canvas handed a
  tool is not left as it was: an ink tool commits an open text session and
  clears a selection, and the text tool restyles the words selected in an
  open box.
  Under the system choice the theme changes at sunset, under whatever the
  hand is doing, so a theme that re-sent the tool would do one of those to
  work nobody touched (decided I5; ink-06, deepen-canvas-03).
- `undoTyping`, `redoTyping`: one-way. The text view's own manager answers
  and nothing is reported back.

The runtime, `CanvasRuntime`. `EditorBinding` holds the runtime as one of
these and nothing narrower, so the close path a test proves is the one
production runs; there is no fallback for a surface that cannot answer
(decided I2; deepen-canvas-02, deepen-editor-02, simple-canvas-02):

- `retireAll`: tears the runtime down, which is terminal (see Lifecycle),
  and retires every live page. It returns the pages whose retire a stroke
  deferred; each of those reports `retired` when its use ends. There is no
  per-page retire on the seam, because nothing outside the runtime retires
  one page.
- `setUndoAvailability`: whether undo and redo are available, as the
  notebook says; see Undo.
- `setChromeInsets`: how far in from each edge the editor's chrome
  covers the canvas, and how much of that is the toolbar's. The runtime
  places the page inside them and clips nothing by them, and moves the
  page for each kind by its own rule (*A docked pane keeps the zoom; the
  toolbar is made room for only at the fit*). Told, never asked, and
  restated whenever the chrome moves: a sidebar opening, the toolbar
  parked on another edge, the other layout chosen. Not on
  `CanvasSurface`, because the notebook has nothing to say about it.
- `setZoomWindowPlace`: where the zoom window stands on the canvas while it
  is out, or nil in a window too small for one. Told, never asked, and
  restated as the window or what is docked in it changes.
- `setCardCover`: how far a shape's card reaches into the canvas from its
  top edge or its foot, and nothing while there is none. Told, never asked,
  and restated as the card comes, goes or changes ends.
- `mark`: brings places on a page into view, clear of the chrome, and once
  the page is at rest rings them. The ring fades by itself after a moment,
  or as soon as a tool use, a tap, a scroll or a zoom begins, and is gone
  at once when the page is laid out at another size. It takes no touch, so
  a Pencil that lands on it draws. It is the runtime's to show and to
  forget: the notebook never hears of it, so nothing can save, export or
  undo it.
- `isStrokeInFlight`: whether any canvas, a departing one included, has a
  stroke in flight. This is the one fact the binding asks of the runtime
  rather than is told. It reads the answer at the moment an undo or an ink
  report arrives and keeps no copy, because the stroke is the canvas's
  and only the runtime can say whether one is open. `TNCanvas` itself still
  asks nothing (decided I1).
- `shownPart`: the part of a page on the screen clear of the chrome, or nil
  when none is. The second fact the binding asks for, on the same terms:
  read at the moment something is put on the page, and never kept, because
  where a page is looked at is the canvas's.
- `writingPlace`: where the writing its card is about stands on the canvas, as
  `straighten` has it drawn. The third fact the binding asks for, on the same
  terms: read when the words have come to a stand, for the card to make way
  for them, and never kept.
- `zoomToFit`: the whole page in view, or all of a board's ink.
- `place(at:)`: the page at a point of the canvas's view, and the point of it,
  for something let go there; nil beside every page.
- `selectInserted`: what the notebook has just taken from Insert, one layer or
  a whole element, to be selected on the page itself when the composite that
  has it lands. Anything the person does before then, a stroke above all, calls
  it off.
- `requestElement`: *Save as element* for what is selected on a page, as its
  menu asks it; answered by an `elementRequested`, or by nothing.
- `showWriting`, `straighten`, `finishWriting`: whether the card for a
  selection's writing is up; the writing drawn where each move has it, over
  a moment or at once, with the page's ink as it was; and the end of that,
  with the one edit that keeps it or with none, which sends it back
  (*Straightening moves a person's own strokes, a word at a time*).
- `audienceView`: another view of the page being read, for those it is
  presented to, that follows it by itself. Black while the environment's
  `audience` is nil or blank.
- `asideView`, `installAside`: the canvas My notes are written on, one for as
  long as the runtime lives, and what is beside a page, or nil while that is
  not known, when nothing can be written there.
- `openWheel`, `letGoOfWheel`, `closeWheel`: where the wheel's places are,
  and whether a squeeze or the tip holds it; the squeeze let go; and put it
  away (*The wheel is the editor's, drawn by the app, and aimed by the
  canvas*).
- `endToolUses`: the app left the foreground, so nothing can touch the
  canvases, and a tool use UIKit did not end, ends. Told, never asked;
  see *Every tool use ends* (decided I2, card 09 C3).
- `commitTextEditing`: an open text box is committed as a tap away
  commits it. Every live canvas with a box up ends its session and
  reports `textEditingEnded` with the whole value before the call
  returns, so the notebook holds the words, and the session's history
  entry, when the caller's next line runs; a canvas with no box up does
  nothing, and the only answer is the `endTextEditing` that report earns.
  A canvas still opening its box, from the text tap until the composite
  that leaves the box out lands, has no view to commit and does nothing
  either, so the notebook's session survives the call. The command
  answers nothing, and no caller asks after it: an insert that would
  record an entry on a page whose session is still open is the
  notebook's to refuse, and it does (*An export or an insert commits an
  open text box first*). Told before the forced save on backgrounding
  (*Going to the background commits an open text box before the forced
  save*), before an export, and before every insert and everything done to
  a page (*An export or an insert commits an open
  text box first*) (decided R2-08; arch-app-02, policy-03).

Reports, `CanvasReporting`:

- `inkChanged`: the page's ink after a tool use changed it: a stroke
  landed, an eraser took or masked ink, or a lasso selection moved or was
  deleted. Sent once per use, when the Pencil lifts, never during one.
  When a hold made the stroke that landed into a shape or a straight
  line, the report carries the stroke as the hand drew it as well, and
  the notebook records two entries, the stroke as drawn and then the
  shape in its place, and runs no gesture on either, so one undo puts
  back what the hand drew (*Draw and hold makes the shape a stroke was
  meant to be*).
- `asideChanged`: all of what is written beside a page, after a lift. No part
  of the page's ink, with no `InkSeq`: the notebook never answers it.
- `layerTransformed`: an image or PDF layer's new transform, from a drag of
  its frame; answered at once with `.accepted` or `.refused`.
- `layerMoved`: a link or text layer's new origin, and nothing else, from a
  drag of its selection frame; answered the same way. The report carries
  no rect and no transform, so the frame has no way to ask for a size or a
  rotation it may not change (*A layer placed by a rect is dragged whole;
  its frame never resizes or rotates it*). A text box's size reaches the
  notebook only inside its text session, in the rect `textEditingEnded`
  carries (decided R2-09).
- `textTickRequested`: a checklist item's circle, tapped on text that isn't
  open. Answered by the composite that draws it, as one entry.
- `taskTickRequested`: a handwritten task's circle, tapped. Answered as an ink
  edit is, or by a composite for one on a folded note, as one entry.
- `taskDayRequested`: *Choose a day* in a selection's menu, with where the menu's
  button is. The editor puts a calendar up there, and each day tapped in it comes
  back to the canvas as an edit of what is selected.
- `textStyleChosen`: a font, size, color or alignment picked over the
  keyboard with nothing selected, which the next text begins in. The
  editor keeps it in the palette; the notebook is not told.
- `textMadeRoom`: the page's own text grew or shrank above a height, and
  what is below there moves as far. Answered at once with how low the text
  may go, and by an ink restore or a composite as any edit is (*Text is
  typed three ways*).
- `textRanOver`: the page's own text no longer fits, and the next page
  takes what is left. Answered at once with whether it did; if the caret
  was in it, by `beginTextEditing` on that page, with the caret's place.
- `layerDeleteRequested`: answered by an `updateComposite` that omits the
  layer, which is also what takes the selection frame down.
- `layerLockRequested`: lock or unlock, answered by an `updateComposite`
  whose layer list carries the flag.
- `imageBackgroundRemovalRequested`: previews an unlocked image in the
  editor. Apply writes a new asset and replaces the existing layer's asset
  reference, in one undo step. The layer keeps its position in the stack,
  placement, and pixel size. Cancel leaves the page as it was.
- `movingLayersRequested`: the selection's unlocked layers, asked for as
  they are selected and again for each new picture of their page. Answered
  by `installMovingLayers`: for each picture of the page they are in, the
  layers as one image and the renders below and above it. The canvas takes
  the answer only for the selection that asked.
- `noteKeepRequested`: keep one of the assistant's notes as text, answered
  by an `updateComposite` whose layer list holds the text box in its place.
- `askRequested`: a stroke selection's Ask, with the selection's frame on
  the page and where it is in the window. Answered by nothing on the
  canvas: the editor holds the question until it is put or set aside, and
  the selection stays up. While an answer to it is worked on, the canvas is
  told so (`showAsking`), and that lasso, not one drawn after it, has the
  light the Ask pane's composer has (the maintainer, 2026-12-22: "i want the
  lasso selection to have the border rainbow effect").
- `writingRequested`: a stroke selection's Writing, with where its toolbar
  and its frame are in the window. The editor puts the card up there and
  says so (`showWriting`).
- `writingMoved`: where the two are now, when the zoom window's going, the
  chrome or a turned iPad moved the page under the card, so it goes along.
  Fingers that move the page leave the card where it is.
- `writingPutAway`: a touch on the page or another of the toolbar's buttons
  put the card away, and what is seen is kept; or the ink it was about
  changed or is no longer selected, and nothing is.
- `foundNothingToFill`: paint bucket was tapped where no lines close an
  area, with the box round the Pencil or the finger on the canvas, for that
  to be said beside it. One-way, as `undoTapped` is.
- `tapeLaid`: a strip dragged out with the tape, by the box it covers and
  its color; answered with whether the page takes it, and then by the
  composite that has it. `tapesLifted`: strips lifted or put back, by a tap
  or by `liftTapes`, which asks it of every strip on a page. One-way,
  answered by an `updateComposite`, and the canvas has begun the motion.
- `arrowDrawn`: an arrow dragged from the side of a shape to where it was
  let go, or one of an arrow's ends dragged. Answered with whether the page
  takes it, and then by the composite that has it. `styledSelected`: the one
  shape or arrow that is selected, or nil, for its card; one-way.
- `stickyFolded`: a sticky note to be folded up, or opened. Answered by an
  `updateComposite` and, when ink is written on it, the `restoreInk` that
  takes the ink off the page or puts it back.
- `tableEdited`: a change to a table's rows, its columns or its header, by
  their identities. Answered with whether the page takes it, and then by the
  `restoreInk` for what is written in it and the composite that has it.
- `tableWritten`: strokes put in a table's cells, once the Pencil has been up
  for 0.4 seconds, for their rows to make room. Answered the same way when one
  does, and by nothing when none does. Never made while a stroke is in flight.
- `cellTyped`: a cell to be typed in, answered by `beginTextEditing` as a text
  box is.
- `viewSettled`: a zoom or a pan came to rest showing part of the page at
  more pixels than its composite has, or, for nil, at no more. One-way:
  answered by an `updateComposite` with a detail, and every composite of
  the page carries one until the view is given up or the canvas retires
  (*Rendering*).
- `closeUpSettled`: the same for the part of the page the zoom window
  shows, and the part after it, or nil once it shows none of this page.
  Answered the same way, with the composite's close-up, and by the kept
  composite with the close-up alone when nothing else is new.
- `zoomWindowPutAway`, `zoomWindowWidthsRequested`: the zoom window's Close,
  and its Pen thickness with where that button is. One-way: the window is
  out until the editor says it is not, and the widths are the editor's to
  show and to set.
- `pageBecameCurrent`.
- `pagesTurning`: where the pages are going while they move. A jump
  names the page it slides to as it begins; under a finger, the page
  nearest the middle is named as the drag begins and again each time
  another passes it; and nil follows once they come to rest, after the
  `pageBecameCurrent` of a turn that landed somewhere new. Sent when it
  changes, never per frame. One-way: the editor shows the page count
  from it, the notebook is not told, and the current page is
  `pageBecameCurrent`'s alone. The reason is the maintainer's: the count
  came only once a turn had landed on another page, so a turn still under
  the finger, or one that came back, showed nothing, and "it's not
  reliable" (decided 2026-12-18, the second walk through the build).
- `windowChanged`: the complete set of decoded pages, nearest the focus
  first, which is the order the notebook loads them in. Sent when the set
  changes, never per frame (*The window follows the pages as they move*).
- `boundaryReached`: the end of the page order a pull went past, answered
  by a `setPages` carrying its sequence.
- `linkActivated`: a link layer was tapped.
- `linkTouched`: a finger tapped or held linked words or a PDF's own link,
  or an action of the words' menu was chosen, with where the link goes and
  where it is on the canvas. One-way: the editor follows it, or says where
  it goes beside it (*Links and tabs*).
- `linkAddressRequested`: Link in the bar over the keyboard, with the
  address the words have now. The editor asks, and hands what was given to
  the text view, whose session it is a part of.
- `fontsRequested`: More fonts in the same bar, with the font the words are
  in. The editor holds the ask until the fonts are put away, and hands each
  one chosen to the text view, for the words that were selected.
- `linkTargetRequested`: Edit link, in a selected link's toolbar. The
  editor asks where it goes, and it is answered by the composite that
  draws it so.
- `retired`: the final ink, or nil for a placeholder.
- `undoRequested`, `redoRequested`.
- `undoTapped`: a tap of the fingers that undoes, with the box round them on
  the canvas, for what it took back to be said beside them (*Two fingers' tap
  undoes, and three open the edit menu*).
- `tipHeld`: the Pencil rested where it landed, and where that is on the
  canvas. Answered by `openWheel`, or by nothing.
- `wheelMoved`, `wheelPicked`, `wheelClosed`: the wheel came up or another
  place is pointed at, never per sample; a place was picked, and whether the
  wheel was seen; it went with nothing picked.
- `textBoxRequested`, `textEditRequested`: the tool's style rides with the
  first. Answered by `beginTextEditing` once the composite omits the layer,
  or by `endTextEditing` alone when the notebook opens no session (*Every
  layer carries `locked`*).
- `textEditingEnded`: the whole committed value. Answered by
  `endTextEditing` once the composite has the text.
- `selectionEdited` carries the selected stroke and layer identities and
  one command. The notebook resolves those identities in its current
  revision, validates the whole edit, and pushes any changed ink and layers.
- `copyRequested` and `copyBeforeCut` copy the strokes and layers selected
  on the current page. A cut proceeds when the write succeeds and the
  same selection can still be deleted (*The edit menu*).
- `elementRequested`: *Save as element* in a selection's menu, with the page
  and the selection. One-way: the editor copies it from the notebook, a name is
  asked for and the library keeps it, and nothing on the canvas changes.
- `selectionChanged`: something on a page is selected, or nothing is any more,
  for what asks about it from the chrome; one-way, and told when it changes.
- `pasteRequested`: the edit menu's Paste, with the middle of the part of
  the current page on screen and clear of the chrome, in page points. Answered as an insert is, by
  the `restoreInk` that holds pasted strokes or the `updateComposite` that
  holds a pasted layer.

Sequence numbers only go up, and each kind is its own type: a
`StructureSeq` cannot be passed where an `InkSeq` is expected. A
`setPages` whose sequence is behind the last one seen is a bug, and the
app traps.

## Durable form

A library is one space, `Library.tnspace`, and its assets beside it, in
the app's Application Support and never in Files:

```
TuberNotes/
  Library.tnspace                       the space: SQLite, WAL, every patch
  Assets/<NotebookID>/<AssetID>.heic | .pdf | .m4a
  Assets/Templates/<AssetID>.heic | .pdf    what a saved template prints, and an element's photos
  Recording/                                the recording being made, and no other
```

`Docs/Format.md` is the format's specification, and it binds as this file
does: objects and their fields, patches and packs, the merge, positions,
and what each table holds. The space is a log. Every change is a
**patch**: a numbered set of field values one writer made in one scope,
the library's own for its folders and entries and each notebook's for its
pages and layers. A field holds the value its newest patch gave it, and
what an object is, where it sits and whether it lives are fields too, so
nothing is ever rewritten in place and nothing is deleted by a save: a
page or a layer taken out dies, `alive` set false, and an undo of it
lives again. The Rust core (`crates/tubercore/src/log`) is the one reader
and writer of the space; `TNFormat`'s `Space.swift` is its Swift face,
and `SpaceStore` the one actor that holds it.

What the app keeps in the fields is the values the notebook holds, each
in the shape it had as a file: a page's record (`id`, `width`, `height`,
`paper`), a layer as one layer file was, a folder's record and an item's
trash record as their sidecars were, and the view state as `view.json`
was. A notebook's own page appearance is the word `light` or `dark`, as
UTF-8, in its notebook object's `appearance` field, and the field is
absent when the notebook follows the pages' setting; any other value is a
bad index and refuses the notebook. It is the notebook's, so a share
carries it: a worksheet kept light is light wherever it opens. Setting it
is not an edit: it moves the index, records no entry, and cannot be
undone, as a paper change cannot. The field joins under schema 1, because
*Burn things down with permission* still lets a field join a shape under
its number, and a library written before it holds no such field and reads
as every notebook following the setting, which is what it drew. A test pins the exact key set of every JSON field, and each key has
a test that deletes it and checks the value is refused. JSON is written
with sorted keys and ISO-8601 dates. A page's ink is no JSON: each stroke
is an object under its page whose `stroke` field is the stroke as the ink
engine writes it (`crates/tubercore/src/record.rs`): its identity, its pen
as whole numbers and the brush version, when it was put on the page, and its samples
column by column, time and position as deltas of deltas and the rest as
deltas, every one a zigzag varint, position to 1/1024 point and time to
a tenth of a millisecond. The samples are written once, when the stroke
is born, and never again: a move sets the stroke's `transform`, and an
erase adds an `erase` object under it with its area, in the field `area`
for the standard eraser and `cut` for the precision eraser, so the two
along one line are two objects and each reads back as what it is; an
object with both fields, or neither, refuses its page. A record the engine
refuses refuses its page, a brush newer than this build's among them;
the engine refuses and never traps.

A whiteboard is kept as a notebook is, in a scope of its own: its boards
are objects under it as pages are, a board's record is its `id` and its
ground, a tile is an object under its board that carries its cell, and a
tile's strokes are objects under it as a page's are. Which kind of document
an identity names is the kind of its root object, `notebook` or
`whiteboard`, and nothing else says it. A tile is made with its first
stroke and stays when its last one goes. A new whiteboard has one board
(decided 2026-12-18).

**Schema version is 9.** The space carries it in its `meta` table, and it
is the first thing read when the space opens: a version this build does
not write refuses the whole library by its number, and the space is left
as it was. A newer version is refused in words that say the library needs
a newer TuberNotes; an older one is carried to the current one by a step,
inside the transaction that opens it, and refused only where no step
reaches it. Each step so far is the number alone. 3 adds the kinds a
whiteboard is made of (*Kinds are closed on disk*), 4 the saved
template's and the keys a drawn paper gained with it, 5 the
recording's, 6 the fill's among the strokes, 7 the tape's, the sticky
note's, the shape's, the arrow's and the page's among the layers, a photo's
crop, strokes filed under a sticky note, the side tab, the tag, the task and a
notebook's lock, and 8 the table's among the layers, its rows, columns and
cells, strokes filed under a cell, a page's plies with what is filed under
them, and what is written beside a page (*My notes are beside the page and never
on it*), and 9 how far apart a board's marks are and which point they are
counted from, and a
space at an earlier number holds none of them. So a space at 2, 3, 4, 5, 6, 7 or 8 is
stamped 9 and not another row of it changes, which a test checks row by row
on each corpus. No step reaches 1. A record that carries its own `formatVersion`, a
folder's and a trash record, is read version first, before any key, and
refused by its number at the scope of the item it describes. Adding or
removing a key changes the key-set pins in `TNTests/FormatTests.swift`,
which fail until every field that carries the key round-trips, and once
*Burn things down with permission* has ended it bumps the version too,
with its step. The pins cannot see a bump left out, because they compare
this build's writer to this build's test; the golden corpus can, because
an earlier build wrote it (*A golden corpus pins every version the format
has written*). A new kind bumps it in either regime (*Kinds are closed
on disk*) (decided R2, F1, F2, F3; tests-hostless-01).

**A golden corpus pins every version the format has written.**
`Fixtures/Golden/v10/` holds what a build at schema 10 writes, as it
reaches the disk: one space and its assets, holding the notebooks the
three flows make, one on blank paper
with ink from the fountain, ball and brush pens and the highlighter at
every width, a stroke the standard eraser cut, a dashed line and a dotted one,
two fills, one with a hole
and one an eraser cut, one of the assistant's notes beside the ink,
text in every style, links, bookmarks, side tabs, tags and tasks, one from a lecture PDF with
highlights, a clipping and a photo, and one worksheet written on and
flattened, each written by the real APIs, a create, an import, a stroke,
a text session, a flatten, and the page an import took the place of, dead
in the log; one of rotated pages, on papers with every part of a template
set between them, with a picture above the ink and two pages in its trash;
the one leftover a crash can leave beside them, an asset whose
layer never landed, which the generator places by hand; and the library's
own objects, a decorated folder with a default one inside it, the stars, a lock,
and two trashed items; and a whiteboard of six boards, one on each
ground and one on each that says where its marks are, with ink in tiles on
every side of the middle, a stroke moved from
one tile to another, and a tile rubbed out to nothing; and saved
templates with every key a drawn paper may carry between them, two of them
with artwork, one that was deleted, and a notebook with a page on each, the
last with a text typed each way a text can be; and three recordings, one
paused, named and transcribed, one with neither, and one deleted; and a page
of tape and sticky notes, strips lying straight, turned and locked, and notes
written on, typed on, turned and folded, with one on a board; a photo
cropped and turned; and shapes of every form with arrows of every route
between them, one of each on a board; pages lying on a board, on papers
that carry every key between them, one turned; tables, one typed and written in
with a color of every sort, a row deleted with what was in it and a column
moved, one turned, and one on a board; a page of four plies, one of them
hidden, one locked and one seen through, with a table and a note on two, a ply
that was deleted, and a page whose own ply was; My notes beside a page and
beside a board; and two saved elements, one of them
with everything an element can hold, and one deleted.
`Fixtures/Golden/v2/` to `v9/` are kept as builds at those
numbers wrote them, the input of the step to 10. What a build at 7, 8 or 9 left is read
back by the same tests as what this one writes, page by page, since there is a
real library behind it, and what is put in it afterwards leaves the rest as it
was. The space is copied with its log, then
opened and closed alone, so the corpus holds the one file a closed space is. The
directory sits at the root of the repository and belongs to no target:
the tests find it from `#filePath`, as the structure checker finds the
sources, because `project.yml` sweeps a test directory whole into its
target, and an `excludes:` that kept it out is what the checker refuses,
since the files on disk must be the files compiled (*Structure*).

The generator is a test in `TNTests/GoldenCorpusTests.swift`, inside
`#if DEBUG`, that runs only when `TN_WRITE_GOLDEN` is set, and the
checked-in corpus is its output from one run, edited by nothing after. A
SHA-256 manifest beside the files names each one and its digest, written
by that run and by nothing else, and a test checks it on every run, so a
byte changed in any file is a failure, not a corpus. The rest of the
suite runs in the gate and proves, of the corpus at the current version,
that it opens, always from a copy, through the production readers,
`LibraryStore`, `NotebookStore.load` and `loadPage`, `LayerFile.decode`
and the ink engine, to the values that were written; that every JSON
field encodes again byte for byte, since JSON is written with sorted keys
and ISO-8601 dates; that every page's ink decodes; and that the corpus
carries every kind of layer and paper, and every key the pins name and no
other, those an object may leave out among them, the pins and the corpus agreeing in both directions, so no key is
tested only on a value the test itself wrote. That a space one schema up
is refused by its number and left as it was is proved in the core
(`crates/tubercore/src/log/space.rs`), which alone may write the schema.

A version's corpus is captured from the shape that ships at that number,
after the last change to it: the capture is the last format change of
its version, never an earlier one. While *Burn things down with
permission* holds, a shape may still change under the number it has, and
the corpus follows in the same commit, generated again and never patched,
because a corpus of a shape no build writes pins nothing. Once the
permission has ended, a version's corpus is never rewritten: a change to
the shape is a new number, captured in its own directory beside the old,
`v2` beside `v1`, and the old corpus stays as the input of the step that
leaves its version, read by that step and by no decoder. The reason is what the pins cannot see.
A key-set pin compares what this build writes to what this build's test
says, so a key added to the writer, the reader and the pin together, with
the number left alone, keeps every test green; the first build in a
friend's hands then writes a shape the next build refuses by a missing
key, with no step to carry it, and nothing in the tree says so, because
every notebook there was written by the build that is running. The
corpus is the one thing on disk an earlier build wrote that the present
build must still open, so it is the one test of the format across
builds. And a corpus captured before the last change to its version pins
a shape no build ever shipped, so the first real step would be written
against the wrong input (decided F1, R2; format-09, tests-hostless-01;
simple-tooling notes: the corpus sits outside `TNTests/`).

**Kinds are closed on disk as they are in code.** Layer kinds are
`image`, `pdf`, `link`, `text`, `note`, `tape`, `sticky`, `shape`, `arrow`,
`leaf`, a page lying on a board, `table`, and nothing else; paper kinds are
`blank`, `lined`, `grid`, `dotted`, `image`, `pdf`, and nothing else; a
board's grounds are `blank`, `dotted`, `grid`, and nothing else. A
stroke's brush is the fountain, ball or brush pen, the highlighter or a
fill, by its number, and its line solid, dashed or dotted, and nothing else. A kind
name this build does not write is not an unknown to be carried,
shown or written back: it is a file this build cannot read, refused at
the scope of the file that holds it (*Refuse at the narrowest scope*). A
layer file naming one is an unreadable layer file and refuses its page; a
page record naming one is a bad index and refuses the notebook, and a
board record naming one refuses the whiteboard. A layer
file names its kind in `kind` and carries its payload under a key of that
name; a page record's paper names its kind in `kind` and carries its
payload flat, beside it. In both the name is checked before any payload
key is, so a kind this build does not write is refused by its name,
whatever keys rode with it. A drawn paper's `layout` and `color` are
closed the same way: a name this build does not write is refused by its
name. A new kind is a change to this contract, and it
bumps the format version in both regimes: it is the one change to a
file's shape that *Burn things down with permission* does not let stand
under the number the file already has. The bump lands with its step (*The
maintainer's own library is no longer one to burn*).
The number is what tells an older build it holds a notebook with a kind
it was not built for, and nothing else in the file is asked to. With the
carrying paths gone, nothing in an older build can tell a kind a newer
build wrote from a name corruption left, so a new kind under an
unchanged number would be refused as a broken layer file or a bad index,
at the wrong scope and in the wrong words; the bump is what makes
deleting those paths safe. An older build meets a new kind only in a
notebook at a newer version, which it refuses by the number before it
reads any kind, in words that say the notebook needs a newer TuberNotes:
it never reaches the kind, so it has no path on which to drop one or to
crash on one. The reason is what the carried unknown did. An unknown
paper kept its page as a placeholder but decoded to its name alone, so
the next index write dropped the asset the paper named; a cover drew the
page as blank paper and said nothing; and the kind rode
the seam in every `setPages` for a placeholder that took its words from
the fault instead. A kind carried unknown is a shim for a shape this
build never wrote (*Forbidden*) (decided F3, R2; format-05,
deepen-notebook-06, arch-canvas-06).

**Layers and ink share one order.** Ink is not a layer, but the two lie
in one order, bottom to top, and time is what it is kept in. A stroke
carries when it was put on the page (`created`). A layer starts beneath
all the ink, an insert going over the other layers there, and one brought
to the front carries when it was (`raised`): it is drawn above every
stroke older than that and beneath every stroke since, one of the very
same time among them. So Front puts a photo over writing, and what is
written on the photo afterwards stays on the photo, with nothing kept but
the two times. The layer list is the layers' own order, those beneath the
ink first and then the raised ones by their time. `PageStack` in `TNModel`
is the one place the order is read or changed, and the canvas, a
thumbnail and an export all draw by it.

A fill lies under the lines round it, so it is drawn beneath the highlights
and the pens it shares a stretch of the order with, a newer fill over an
older one. Its time is a new stroke's, later than everything on the page,
unless a line that closes it lies beneath a raised layer: then it is just
before that layer's, so the color stays with its lines and not over the
photo that covers them. Between two raised layers, then, the order is the
fills, the highlights, the pens.

Front gives what is selected a time later than everything on the page,
whatever the clock says, and a new stroke's time is later than everything
on the page too. Back takes `raised` off a layer and puts it first. Ink
moves as layers do: a stroke's record, its time in it, is written once
(*Durable form*), so ink sent to the front or the back is a new stroke
with the same samples, as a recolour is, and ink sent beneath everything
raises the layers that lay under all the ink, which are now above some of
it. A mixed selection keeps its own order. A copy goes on top of the page
in the order the originals had, and a copy of a layer from beneath the
ink stays beneath it. A move that would change nothing is no edit.

A text layer open for editing is out of the order while it is: the composite
leaves it out, and the runtime draws its draft above the ink until the
edit commits, because the draft is typed into and dragged by its border,
and the Pencil's own recognizer must not take its touches (*Rendering*).
Erasing takes ink where it is, under a raised picture or text too: the
order is what hides it, and it is ink like any other. Tape, sticky notes and
tables are the exception, since hiding what is under them is what they are for: no
eraser takes ink through a strip that is down, an open note or a table, and a stroke
partly under one loses only what is in sight. The stroke eraser takes it
whole, as it does any stroke, once it touches a part of it in sight. A
scribble takes nothing through one either.

A page's `inked` field, once set, is never cleared: its ink is saved
whenever it changes, an empty drawing included. A save that changes only
layers sets nothing of the ink. The order was once all layers and then
all ink, with no field for it, because the page file's `inkIndex`, the
ink's position in the stack, was written by every save and read by
nothing that draws. `raised` is read by everything that draws, and says
where one layer is and not where the ink is, so it cannot disagree with
the picture. It joins a layer under the number it has, because *Burn
things down with permission* still lets a field join a shape: a layer
written before it has no such field and reads as beneath the ink, which is
where it was drawn (the maintainer, 2026-12-22: "you can't ever move
images above the ink fix that").

**A page can be in plies.** What a person calls a layer in most apps that
draw, a sheet over the page with its own writing, an eye and a lock, is a
**ply** here, since a layer is already a photo or a text. The word Layers is
for the screen. A ply has ink and layers of its own, in the one order those
share; a name; whether it is hidden and whether it is locked; and how far it is
seen through, 0 to 90 in a hundred. Plies lie one over another between the
paper and the top of the page.

*A page nobody gave a second has none.* It is the page it was before there were
any: its file, its picture, the frame drawn of it and the menus over it have
nothing of plies in them, and Layers, in the page's menu, shows it as the one
layer it is. The first added makes the page's own ink and layers the ply
beneath, and moves none of them: they stay filed under the page, and one small
object beside them has that ply's name.

*One is written on.* Whatever a hand or a menu puts on a page goes on it: ink,
fills, words, photos, shapes, tape, notes, tables, a paste, an element, and
what the assistant places. It is the only one anything can be changed on, too.
The lasso, the erasers, a scribble, Straighten, Writing, Math and Clear page,
which says Clear layer on a page that has them and names it, take what is on it
and nothing of another, whatever is under the tip, so that a
drawing can be written over and rubbed out over and be as it was. A new ply
goes just above it and is the one written on from then. Which one it is, is no
part of the page: a page opens on the topmost that can be written on, and while
the notebook is open keeps the one that was chosen.

*A hidden or a locked one is never written on.* Hide or lock the one that is,
and the nearest above it that can be is, or else the nearest beneath. When none
is left, the next thing put on the page makes a new one, on top, for itself.
So no stroke is refused and none waits, nothing lands out of sight, and what is
locked stays as it is. An answer can be hidden and tried again over a locked
drawing without a visit to the menu.

*What is hidden is not on the page.* It is in no picture of it: the screen, a
thumbnail, the cover, a PDF, a picture, a print, a template made of it, a
GoodNotes file, a whiteboard made of the notebook. Search, Find, Ask and the
assistant's own look at a page don't have it. A locked one is seen, found,
exported and read as any is. Whatever keeps the page whole has every ply as it
is, hidden ones too: a copy of the page, a page moved to the trash, a backup, a
`.spud`, a sync.

*What is seen through is drawn whole first*, and then thinned as one picture, so
writing that crosses itself in it is no darker there. The same on the screen
and in every export.

*What others are for, to the one written on.* What a person sees is what a tool
that only looks has: paint bucket fills up to the lines of every ply in sight,
and the color is the written one's; the eyedropper takes what is there; a tap
follows a link and lifts a strip of tape on any of them, neither being a change
to the page. No eraser reaches ink through a strip, an open note or a table on a
ply above. A note or a table on another ply takes no ink: it goes with what is
on its own.

*Front and back are within one.* A thing is brought to the top of its ply and no
further. Another ply is a move: Move to layer, in the selection's More, puts what
is selected there as a paste would be, where it was on the page, notes and tables
with the ink on them, as one step. The selection is let go of, since nothing on
another ply can be held, and the ply written on stays.

*The assistant's notes are about the page.* A new one goes on the ply written on
like anything else, and each is kept, put away or cleared wherever it lies in
sight, unless its ply is locked.

*A task is on one ply*, its circle with its words, and is ticked on the page as
anything there is changed: while its ply is written on. Home lists the tasks of
every ply in sight and ticks one where it lies, but for one on a locked ply,
which is listed as one that can't be ticked. What is hidden is not listed, and is
listed again when it is shown.

*Every change to them is an edit*, one entry each: adding, naming, hiding,
locking, seeing through, ordering, deleting. Choosing the one to write on is
none. An undo puts the page back whole, the ply that was written on then among
it, so that what comes back can be seen and worked on. Deleting one deletes all
that is on it and asks nothing, since one undo brings it back. The last can't
be deleted. A notebook open to read only changes none, the eye among them.

*Two iPads.* Its name, its eye, its lock, how far it is seen through and its
place are each a field of their own, so two changes to one ply are both kept.
The page's own ply has an identity worked out from the page's, so two iPads
that each give a page its first make one of that and keep both new ones. What
one iPad writes on a ply the other deletes is not among what was deleted: the
ply is there again with that on it, and nothing else.

*A whiteboard has none.* Its ink is filed and drawn by tile, over a board with
no edges, and the pages lying on it are moved and locked as pages are. A
notebook made into one goes as it is seen: its plies in order become the one
order a board has, and what was seen through is paler ink, with its pictures
and words whole. A GoodNotes file is made the same way.

*It costs the ink nothing.* The plies beneath the one written on are in the
page's picture with the paper, so a frame of writing is what it was. Those
above it are one picture laid over the ink, and one that is seen through has the
page's own picture laid over it in part; either way that is one more layer in a
frame, made only when a picture or the viewport changes. A page with neither has
none (*Rendering*) (decided 2026-12-23, with the drawing the maintainer
approved).

**Bookmarks** are a list on the index, at most one per page, each naming
a page the index holds and carrying a title that may be empty. The outline
is that list in page order; nothing else is stored for it. A bookmark is
not a layer, is not ink, and is not undoable. A page moved to the trash
takes its bookmark with it and brings it back (*The page trash gives a page
back*), and a save that drops a page drops its bookmark too.

**Side tabs divide a notebook into sections.** A side tab is an object of its
own in the notebook, with a name, a color and the page it stands at, and like a
bookmark it is not a layer, not ink and not undoable. It is not a page's field,
because one iPad may rename a tab while another moves it, and both have to hold:
each of the three is a field, and the merge keeps each by itself. Its section
runs from its page to the page before the next tab, and pages before the first
tab are in none. The tabs are in page order and in no other, so there is no
order to keep and none to drag them into: a tab moves when it is put on another
page, or when its page moves. The app puts one tab on a page. Two on one page,
which only a merge makes, both stand there, the older first, and the section is
the last one's.

A page that moves takes its tab. A copy of a page has none, since the section it
is in goes on past it. While a tab's page is in the trash, the tab stands at the
page that would follow it, if its section has one left, and is out of sight if
not; nothing about the tab is written, so the page brings it back where it was.
A tab whose page the notebook does not hold, which a merge can bring before the
page, is kept and not shown, and refuses nothing. When an import takes the place
of a blank page, a tab on that page goes to the first page that came in. A copy
of a notebook has the tabs on its copied pages.

A tab, a bookmark and the outline are three things. The outline is the PDF's
own and is read, never made. A bookmark marks one page, to find it again, and is
listed in the side panel. A side tab is a part of the notebook, and the edge of
the page is its list, so the side panel has no second one: a page's cell there
has the tab's color where a section begins. A whiteboard has no edge and its
boards have names, so it has no side tabs. In a notebook open to read only a
tab is tapped and nothing about it changes (the maintainer, 2026-12-22, from the
drawings; what a tab does with its page, 2026-12-23).

**A tag is a word the library has, and a mark on a page.** The word is an object
of the library's, with a name and a color, so it is the same everywhere. A page
or a board that has it holds a field of its own for it, so two iPads that put
two tags on one page keep both. The mark says what the tag was called as it was
put on, and that is read only where the library never had the tag; everywhere
else a tag is called what the library calls it. So a rename writes one name in
one place, and a page tagged on another iPad meanwhile has the new name when the
two meet. A delete is of the library's object too. It writes no page, and holds
against a page tagged meanwhile.

A tag's identity is made from its word and not minted, so the same new word on
two iPads is one tag. Once that tag was renamed or deleted the word makes
another, so a word used again is not back on the pages it came off. Two tags
that come to one name, by a rename or by a merge, are shown and changed as one.
Capitals make no difference, and a name is one line of at most 30 characters,
without the # it may be typed with.

A tag on a page is not ink, not a layer and not undoable, as a bookmark is not.
It says what the page is about, so a copy of the page has it, and so has the
page pasted into another notebook; a board made of a notebook's pages has the
tags of all that are on it. A page keeps its tags as it moves and through the
trash. When an import takes the place of a blank page, its tags go to the
first page that came in. In a notebook open to read only none is put on, taken
off or changed, and a tap still shows where a tag is.

Tags are for finding a page in the library, so they are not drawn in a PDF or a
picture, and GoodNotes has nothing for them. A `.spud` has them, called what they
are called as it is made. The library it is opened in uses its own tag of the
same name, and is given the ones it has not (the maintainer, 2026-12-22, from
the drawings; how a tag is kept and what goes out, 2026-12-23).

**A task is writing with a circle beside it.** *Make task*, in the menu of what a
lasso took, puts a circle before the writing and nothing more: the words stay the
strokes they were, where they were. The circle is the one a typed checklist has,
and a tap of a finger ticks either, so there is one thing on a page that says "to
do" and not two. A checklist's rows are tasks: they are on Home's Tasks with the
handwritten ones, and *Make task* on typed words makes them a checklist. A task is
found, moved, ticked and listed the same whichever it is, but for its day, which
only a handwritten one can have: a row of typed words is a line of its text and has
no place to keep one.

The circle is ink, a fill of its own shape, and so is the check over it. So a
task is moved, turned, copied, undone, put on a sticky note, drawn in a thumbnail,
a PDF, a picture and a GoodNotes notebook as ink is, with nothing made for it. What
says that some strokes are one task is kept with the page, a field for each task
that names its words and another for the day it is due, so that what two iPads
do to two tasks at once is all kept. A task is done while its check is on the
page, and nothing else says so.

What an edit leaves of one:

- With all of a task's words a loop takes its circle, with some of them those
  alone, and with nothing but the circle the whole task. Moved words that leave
  others behind are still of the task.
- The circle goes with the last of the words, whatever took them: an eraser, a
  scribble, Delete, or typed words in their place. A task some of whose words were
  rubbed out is a task of the rest.
- An eraser over the middle of the circle takes it, and its check, and what is
  left is writing. One that only grazed it takes nothing of it.
- A copy, by Duplicate, a paste or a copied page, is another task, ticked as the
  first was and with its day. Words copied without their circle are writing. So
  are words moved to a sticky note the circle is not on.
- Straightened, the circle goes with the word it is before. Turned to typed
  words, a task's line is a checklist's row, ticked if it was, and its day is
  gone.
- A notebook made into a whiteboard keeps its tasks. On the board their words are
  writing, with no circle, or one thing to do would be on Home twice and be ticked
  in one of two places. Nothing is typed on a board, so a checklist there came from
  a page, and is ticked where it lies and is none of the board's tasks. A task made
  on a board is one.
- A flashcard made of a task has its words and not its circle.
- *Make task* on writing that is partly a task's makes one task of all of it. On
  more than one line it offers a task for each as well.
- Every one of these is one step to undo, the tick too, and none is done in a
  notebook open to read only.

A circle, a check and a task's identity come from the strokes the task was made of
and are never minted, and their records are the same whoever writes them. So two
iPads that make one task of the same words, or tick it, wrote the same thing; and
one that gave it a day, one that moved it and one that ticked it all keep what they
did. A task taken off on one iPad and ticked on another meanwhile is off: a check
with no task under it is not read.

A task has a day and no time, and there is no reminder. A reminder would need
leave to send notifications and a way to take back one set on another iPad, for
something the person asked only to have written down (decided 2026-12-23, from
the drawings of 2026-12-22).

**Paper** is either drawn or an asset. Drawn paper is `blank`, `lined`,
`grid`, or `dotted`: marks drawn over a page already filled with its
ground (*A stroke is kept once and drawn two ways*), and `blank` is that
page with no marks. There is no drawn paper that draws
nothing. The file once named one, `none`, "not even a white ground", but
nothing is ever under drawn paper and `Renderer.drawPage` fills every
page with its paper before it draws any, so `none` and `blank` were one picture
under two names: page setup offered both, and the notebook turned the one
into the other when a new page copied its paper. A kind no picture can
tell from another is a name with nothing behind it. It goes at the reset
of every version to 1, while *Burn things down with permission* still
lets a kind leave a file under the number the file carries (decided R2;
simple-canvas-05, thermo-canvas-05). Asset paper is an image (`.heic`) or
one page of a PDF (`.pdf` plus a page index), stored with the notebook's
other assets and named from the page's record:

```json
{ "id": "UUID", "width": 612, "height": 792,
  "paper": { "kind": "image", "asset": "UUID.heic" } }
{ "id": "UUID", "width": 612, "height": 792,
  "paper": { "kind": "pdf", "asset": "UUID.pdf", "sourcePageIndex": 3 } }
```

**A drawn paper is a template: a pattern and what a person chose about it.**
Every key but `kind` is absent when it says what its absence says, and there
is one way to write a template, so a key that spells out a default is refused
as a key this build would not write:

- `spacing`: how far apart the lines, squares or dots are, in points, from 5
  to 72. Absent, it is 24 for `lined` and 18 for `grid` and `dotted`; `blank`
  has none.
- `weight`: how thick every rule is, in points, from 0.25 to 3. Absent, it
  is 0.5. A dot grows with it.
- `color`: the ground. The five that came first have names, `yellow`,
  `green`, `blue` and `dark`, and white is the absence; any other color is
  its hex, `#F4C2C2FF`, always opaque.
- `lineColor` and `marginColor`: the color of the pattern, and of the rules
  that set a page out. Absent, each is automatic: gray, but red for the
  rules of a layout with one down the page, as on a legal pad, and moved away
  from the ground only as far as it must be to read on it. `blank` has no
  lines, so no `lineColor`.
- `layout`: how the page is set out. One a build had a name for before a
  person could make their own keeps it, `cornell`, `legal`, `twoColumns` or
  `threeColumns`; any other is an object of what it has. `margins` is how
  far in the marks begin on each side, `columns` and `rows` how many areas
  there are, `gap` what is between two, and `frames` a rule round each.
  `header` is a rule at the top margin, `footer` how much of the page's
  height is set off under one at the foot, and `side` a rule down the page:
  `at`, its share of the width, `double`, and `clear` when the lines begin
  at it. `checkboxes` puts a box at the start of each line, and `staff`
  gathers lines into groups with a gap after each; both are `lined`'s
  alone. Absent, a `lined` page begins 72 points down and is otherwise
  ruled from edge to edge.
- `artwork`: what is printed on the page over its pattern, below.
- `planner`: the date the page is of, for a page of a planner (*A planner page
  knows its date*). It is `blank`'s alone, with no `layout`: such a page is
  ruled by its date.

```json
{ "id": "UUID", "width": 612, "height": 792,
  "paper": { "kind": "lined", "spacing": 20, "layout": "cornell", "color": "yellow" } }
{ "id": "UUID", "width": 612, "height": 792,
  "paper": { "kind": "lined", "color": "#F4C2C2FF", "layout": { "margins": { "top": 90, "leading": 36 }, "columns": 2, "gap": 24 } } }
```

Cornell, Legal and the column papers are values of that one model and have
no code of their own: `PaperRenderer` draws what a layout says and knows no
layout by name. A page written before a person could set these keeps its
bytes and draws the same pixels, which a test holds against the drawing code
they had (`TNTests/PaperTests.swift`). Spacing was once a constant of the
build that drew the page, because nothing could change it. A person changes
all of this now, so the page is the one authority, and a default is what an
absent key means for good. A share of the page is used where a layout must
hold on every size, a cue column or a summary, and points everywhere else.
What the model cannot say, the names of the days on an undated planner among
it, is artwork and never a case in the renderer, but for a dated planner's
page, which must know where each hour of each day is (the maintainer, 2026-12-22).

**Artwork is print, and never stuck to a color.** A drawn paper may carry
one picture, `artwork`: an `asset`, the `sourcePageIndex` of a PDF, and
`colors`, `kept` when it is shown in its own. It lies over the pattern and
under every layer and the ink. It is part of the paper, so nothing erases,
selects or moves it. It is drawn as large as the page has room for in its own
shape, in the middle, and never stretched. On a light page the ground shows
through its white, and on a dark page its lightness is turned over first and
its hues are kept, so black print reads as white print; with `colors` kept it
is drawn as it is. The asset lies beside the notebook's others, and a paper
whose artwork is missing is a paper whose asset is missing (the maintainer,
2026-12-22: "a user creates a template, the template is stuck to that color
... just make it better").

```json
"artwork": { "asset": "UUID.pdf", "sourcePageIndex": 0, "colors": "kept" }
```

**A planner page knows its date.** A page may be of one day, one week or one
month: its paper has `planner`, the `span` and the `first` day, as days since
1 January 1970, which is a date and no moment, in no zone. A week's first day is
the Sunday or the Monday it began on where it was made, and a month's the one
its first row begins with, and it stays so: what is written on Tuesday is on
Tuesday on an iPad whose weeks begin another day. Where everything is comes from
the page's size and that date alone (`PlannerLayout`): seven columns alike, or
one, with a line for each hour from 7 in the morning to 9 in the evening, or a
month's days in rows. The words are the reader's: the names of the days in
their language, and 12 hours or 24, as their iPad has them. All seven days are
as wide as each other, since an event on a Saturday needs its place as much.

The page after one, pulled for or added beside it, is the next week, or the
next day or month, and before it the one before; between two there already are
it is the nearest there is no page of. Offered in the picker, a dated paper has
the date its page would have, which the person can change there: beside no other
of its kind that is today's. A copy of a page keeps its date. A template saved
from one is the paper, and takes a date when it is used.

```json
"paper": { "kind": "blank", "planner": { "span": "week", "first": 20808 } }
```

**The iPad's calendars are drawn on a planner's page and never kept with it.**
What the person has on in their calendars shows on its day and at its hour,
under the ink and every layer, as a picture the page is given and not as
anything on it: it can't be selected, erased or moved. It is this iPad's. The
events are read when the page is near, again when anything in the calendars
changes, when a day begins and when the time zone does, and held in memory:
never in the notebook, a patch, a thumbnail or a cover, an index of what is
written, a sync, a backup, a `.spud` or a GoodNotes file, a flashcard, or
anything an assistant is sent. The same page on another iPad shows the
calendars turned on there, or none. A PDF, a picture and a print made here do
show them, since what is written beside them is about them, and the person can
leave them out: Export has a switch for it whenever there are some. Which day
is today is marked on the screen alone.

The app reads calendars and writes nothing to one: there is no way in it to.
iPadOS is asked for permission when the person turns calendars on, and not
before, with what it is for said first. Then their own calendars show, and
those somebody publishes, holidays and birthdays among them, wait to be turned
on. Refused, the panel says how to allow it in Settings. An account is the
iPad's, so adding one is done in Settings too. Calendars, in the page's menu, is
there only while a page with a date is being read, and Settings has the same
switches once the person was asked. Which calendars show is kept on this iPad
and in no backup or sync: another has its own, under other names.

An event is where it falls by the clock of the iPad showing it, in that iPad's
time zone, and on the day the clocks change at the hour on the wall. One over
midnight is on both days; one a day long or longer is with those that last all
day, in a band over the hours, one bar for all its days, two bars and then a
number of how many more. Events at one time share the width of the day, which
one alone has all of, on a day's page as on a week's. One that begins before the
first hour or after the last is at that edge, a line tall at least, and says
when it is. A title goes on to another line between words, and a word with no
room is cut. On a month's page events take the upper part of the day. An invitation the person declined and
an event that was called off are not shown (decided 23 December 2026, with the
drawing the maintainer approved).

Paper is not a layer: it cannot be selected, moved, or deleted, and it
always fills the page. **A new page copies the page it goes beside**,
its size and its drawn paper, unless its creation specified them: a pull
past either end copies the page at that end, and a page added after
another from the pages sidebar copies that one. It copied the current
page once, which is another page whenever two are in view. Add page offers the template of the page being
read, by name. After asset paper a new page is `blank`. Asset paper is
drawn to fill the page rectangle exactly and is never stretched: the
page's geometry is set from the asset's aspect when the paper is
applied, and asset paper can only be applied to a page with no ink and
no layers; a page with either is refused. Drawn paper can be applied to
any page whose paper is drawn, whatever ink and layers it holds. **A
page whose paper is an asset keeps it.** Every paper change on a PDF
page or a photo, drawn or asset, is refused, and a photo is refused
before its asset is written, so the refusal publishes nothing. The
reason is Undo: a paper change records no entry (*Undo*), so one tap on
a lecture slide would take the slide with nothing to bring it back. Until
a paper change can be undone, the page keeps what it has. The paper a page
already has is no change: setting it again writes nothing and refuses
nothing (*One save*) (decided U1; round-two
call: a paper change on a PDF or photo page is refused; policy-01).

Asset paper on a page made here comes from three places, and each is an
asset import followed by a paper change on an empty page: a photo, a page of a PDF, or a
**flattened page**, which renders another page's composite and ink to an
image at asset resolution. Flattening does not change the source page.
Importing a PDF creates one new page per PDF page, each with that page as
its paper, and what someone put on it in another app (typed notes,
highlights, a filled-in form) is part of that paper; the `pdf` layer kind is for a PDF clipping placed on a page.
One picked in New's Import or opened from another app becomes a notebook of
its pages, named for the file, in the folder in front.
A GoodNotes notebook brings its papers in with its pages.

**A GoodNotes notebook comes in as a notebook, and a whiteboard as a
whiteboard.** A `.goodnotes` file, picked
in New's Import or opened from another app, becomes a new notebook in the
folder in front: every page in its order, at its size and on its paper,
with its ink as strokes, its pictures as image layers and its typed text as
text boxes, all of which can be edited as if they were made here
(`Docs/GoodNotes.md` has the format and what each thing becomes). Its own
page appearance is light, as GoodNotes showed it, and can be changed as any
notebook's can. It is made
as a duplicate is: every identity in it is new, its pages and assets are
saved first, and the library names it last, so one that is refused or
stopped leaves nothing. A stroke or a layer keeps its place in the page's
one order (*Layers and ink share one order*), its time counted back from
the import's, because GoodNotes keeps no times but one: where in a recording a
stroke was drawn. Its recordings come in as the notebook's own, with their
audio as it is and their transcripts, and a stroke drawn meanwhile has the time
it was drawn, as one drawn here has. Where that time and the page's order
disagree, as for a stroke brought to the front since, the order wins (the
maintainer, 2026-12-26: "We want to aim for as perfect of an import as
possible"). The bytes are somebody
else's: what cannot be read as a notebook refuses the file, saying what is
wrong with it, and never traps. What is left out of a notebook that does
come in is counted and said in the banner, and so is a change to its pages
this build cannot read. A whiteboard's boards keep their size, with the
middle of what is on each at the board's own middle, and its camera takes in
all of it; one wider than a board is scaled down to it. Nothing is typed on a
board yet, so its typed words come as clippings: they move and can be
deleted, and can't be typed in ("they should come in as whiteboards", the
maintainer, 2026-12-22). A board named in GoodNotes keeps its name. The maintainer asked for the import
("we need to let users be able to import from goodnotes"); it brings things
rather than pictures of pages so that the notes can still be worked on
(decided 2026-12-22).

**A board from GoodNotes keeps its grid.** Its ground is the one it had, and
the marks lie under the writing where GoodNotes drew them: 25 of GoodNotes'
units apart, and counted from GoodNotes' own corner of the board, wherever the
middle of what is on it came to lie here. The ground says both, since neither
is a board's own here, and says them on a blank ground too, so another ground
picked later lines up as well. Where a board is scaled down the marks are with
it, so what is on a line stays on it. The writing is never scaled to fit our
marks: a pen would then draw another line than the one beside it. A file names
the dotted ground by a paper, and one that names none is taken as dotted,
which is GoodNotes' own choice; one that names another comes in blank, and the
person is told (`Docs/GoodNotes.md` says which of this was measured and which
is inferred). The reason is the maintainer's: "it doesn't line up with what I
originally had. I do not write in the middle of the line [...] I want it to be
as identical as possible" (2026-12-24).

**What came in differently is listed, by notebook.** Each notebook that isn't
just what GoodNotes had is named, with its folder and each thing that differs,
counted by kind and not as one number, and so is each file that was refused
and why. A tap opens the notebook at the first page concerned. The banner at
the end offers the list, and Settings keeps it under the import, since a
person with hundreds of notebooks looks at them later and not at once. It is
kept past the app's life for the same reason, in the space's local table: it
is about this library and this device's import, so no other iPad is told, and a
notebook is held by its identity, so one renamed or moved is still found, and one
deleted is off the list. A name is kept only for what was refused, which has
nothing here to ask. A person takes an entry off when they have looked at it, or
all of them (the maintainer, 2026-12-24: "show me, I want to see what is
different. Because if I have 200 notebooks, I can't tell which one's actually
different").

**GoodNotes' backup comes in as one folder.** The backup is one zip of every
notebook. It becomes a folder named for the file, at the top of the library, with
GoodNotes' folders inside it, each in the nearest of our colors and symbols,
and every notebook where it was, under the name its file has. Each comes in as
one picked alone does, and one that is refused stops none of the others: the
banner says how many came in and names what did not. The zip is read a part at
a time where it lies, never copied or held whole, since one is as big as
everything a person has written. What is in stays in when the import is
stopped or the app ends, and the same file again adds only the notebooks that
are not in its folder by name, and changes none that are, with two exceptions.
A notebook that came in before recordings did gets the recordings of its file,
but for one it has already or had and was deleted, each known by when it began;
nothing on its pages is changed, so what was drawn meanwhile keeps the time that
import gave it. And a board that came in before boards kept their grid gets the marks it had in
GoodNotes, if it is blank or somebody put dots back by hand. One with a grid
keeps it: that is a choice. Only the ground is written, whatever was written on
the board since, so nothing is moved or lost, and nothing is there to undo. The
board is known by the strokes that import made, wherever they lie now; the
marks go where most of them were moved, and a board whose writing was all turned
or resized is left as it is and listed. The banner says how many boards were lined
up and how many recordings were added. A notebook no import has looked at since
there was a list is looked at too, and put on it, and once more since recordings
come in, but one a person took off the list stays off it. The maintainer asked
for it with a backup of their own ("so we can make a single .zip from
goodnotes so add this as a feature"). It is picked in Settings, under Backup
& sync, or opened from another app, and not in New, since an import this
big isn't frequent (2026-12-22).

**Files come in one after another.** Any number are picked in New's Import,
opened from another app, or dropped on Home, where a folder they are dropped
on is the one they go into. More that arrive while some are coming in wait
behind them. One that is refused stops none of the others, Stop ends the ones
still to come and leaves what is in, and what came of them all is said once, at
the end. One picked or opened alone opens when it is in. Several do not, and
nothing dropped does: whoever drags files has Home beside the app they are in,
and may have more.

**A PowerPoint deck comes in as the PDF the system draws of it.** Each slide
is a page at the slide's own size, in the deck's order, with that page of the
PDF as its paper, so what comes after knows no other kind of paper: the words
are found, the links open and a page is written on as any PDF's is. A deck is
picked in New's Import or opened from another app, and becomes a notebook
named for the file in the folder in front; or it is picked where a PDF can be,
in Insert and Add page, and its slides go where the PDF's pages would. It is
kept as the PDF alone, and what is in the deck that a page can't hold (a
video, an animation, a sound) goes. **Hidden slides and speaker notes are left
out.** The banner says how many slides were hidden; the notes aren't
mentioned. Slides going into a notebook that is open to read only are refused
as a PDF's pages are, when they are asked for and when they are done.

**Every slide comes in, or none does.** The import is refused, naming the
slide, when the system gives nothing for one, and it is refused in words when
the file isn't a deck, has a password, is damaged, is over 1 GB or unpacks to
over 2 GB, has nothing to show, or has slides no page can be. The notebook is
made as an imported one is: whole, and named by the library last, so a deck
that is refused or stopped leaves nothing. A slide is drawn alone, as a deck
of its own with only the parts it needs, because the system leaves shapes of
earlier slides on later ones when it has the whole (seen on iPadOS 27.0); it
also keeps a deck that is mostly videos small in memory. What the system
loses or gets wrong that the file says is put right before and after it draws:
mathematical letters, turned and flipped pictures and words, raised and
lowered letters, text shrunk to fit, and a stand-in for a font the iPad
lacks (`SlideMarkup`, `SlidePage`). A font a person added to this app gets a
stand-in too, because another process draws the slide. A `.ppt`, from before
2007, is drawn whole and as the system has it.

**A deck runs nothing and fetches nothing.** It is opened in the system's web
process, in a view that keeps nothing and is gone when the import ends, with
scripts off and a rule that refuses every address but the deck's own, so a
picture the deck keeps on a website isn't loaded. The maintainer asked for the
import ("stuff like pdfs and slides"); drawing decks here instead would be a
renderer of a format of thousands of pages, and sending them to a service
would send a person's files away (decided 2026-12-23).

**A Word document comes in as the PDF the system draws of it, on the pages
Word had.** It is picked, kept, refused, stopped and shut off from everything
as a deck is, by the same code (`OfficePrinter`), and its pages go where a
deck's slides would. `.docx`, `.docm`, `.dotx` and `.dotm` are one format, and
what a file is is read from it and not from its name, since a `.doc` is often
an `.rtf`. A `.doc`, from before 2007, and an `.rtf` come as the system has
them, on pages; a `.doc` loses its own page breaks, which this app doesn't
read.

**The system makes one long page of a document, and this app makes pages of
it.** The system still sets every line. They are taken into pages of the
document's own paper one after another, and what a page has no room for goes
on to the next from a line of a paragraph or a row of a table (`WordPage`).
**A page ends where Word's did when it saved the file**, if the file says so,
because a person who was told "page 4" wants page 4. What is then a little too
long, the font being a stand-in, is drawn smaller to fit, to no less than three
quarters of its size. Past that, or in a file that doesn't say, a page ends
where it is full, which can be a few lines from where Word ends it.

What the system loses that the file says is put back before and after it draws
(`WordMarkup`, `WordFacts`): page, column and section breaks; the header and
the footer on every page, with the first page's and the even pages' own and the
page's number now; footnotes at the foot of their page, and endnotes at the
end; the document's defaults and its tables' styles; cells that go down over
rows; where a picture or a text box lies and how the words go round it; and
formulas, set as the app sets its own and found by their words. A stand-in is
as wide and as high as the font it stands for (`StandInFonts`). Changes that
were tracked come in as if accepted, and comments are left out.

**The library goes out as GoodNotes backs its own up.** Export to GoodNotes,
beside that import in Settings, makes one `TuberNotes.goodnotes.zip`: a
`.goodnotes` file for every notebook and whiteboard, in the library's
folders, each in the nearest color and symbol GoodNotes has. What is in the
trash stays out of it. Things go out as things, as they come in: a stroke is
a line that can be selected and erased, typed text is text, and a picture is
a picture (`Docs/GoodNotes.md`, *What each of ours becomes*). Where GoodNotes
has nothing like it, as for a fill, a picture of it lies in its place, never a
line it was not. The export changes nothing in the library; an open notebook is saved first, so that what is on
screen is in it. A notebook with a page that does not read, or one that names
an asset that is not here, is left out whole and named, and stops none of the
others, for a page leaving the app must be whole (*Rendering*). What GoodNotes
has no place for, such as a recording, is named once, at the end. It is as
big as everything a person has written, so it goes to
disk: a page at a time into a temporary file, protected as the library is,
which is deleted when the person is done with it, when another is begun, and
when the app next starts. The maintainer asked for it ("we need a way to
export back into a goodnotes .zip if a user wants to migrate all their data
to goodnotes", 2026-12-22).

**Share on Home makes a PDF of each notebook chosen,** every page of it as it
was last saved, an open one saved first, and hands them to the system's share
sheet. They are such temporary files too, since many at once are more than
memory holds, and are deleted when the sheet has gone. What needs choosing,
which pages, a picture, a `.spud`, is the export sheet's, in the notebook. A
page that can't be read or drawn refuses its notebook and names it, and stops
none of the others.

**A notebook goes out whole as a `.spud`, and comes in as another.** The
file is the app's own (`Docs/Format.md`, *A notebook in a file*): one notebook
or whiteboard, every page or board of it, still editable, with its assets and
its recordings. It is the document as it is when it is sent and nothing it was
before: written again under identities of its own, by a writer made for the
file, so no log goes with it, and nothing deleted, no page in its trash, no
deleted recording and no asset only those named. A stroke erased in part is
the one thing that goes with what was taken from it, since it is drawn from
its whole record and its mask. What is on screen is saved
first, and one that will not save, or that has a page or a recording that does
not read, is not sent. The bytes that come in are somebody else's. All of
them are read, away from the library and in memory, before the library is
written: a hash, a signature or a checksum that is wrong, a part missing, over
or by another name, or anything the app itself would refuse to open refuses
the whole file, and a newer file is refused in words that say it needs a newer
TuberNotes. None of its patches enters the library's log. What was read is
written there as a duplicate is, under new identities, and named last, so a
file refused or stopped leaves nothing, one opened twice is two notebooks, and
a person's own never meets the one it was made from (the maintainer,
2026-12-22: "users must be able to also export notebooks/whiteboards as
.spud").

A page whose paper asset is missing is refused, and the notebook still
opens. A page record naming a paper kind this build does not write is not
the page's fault but the index's, and refuses the notebook (*Kinds are
closed on disk*).

**Geometry** is per page, chosen when the page is created from a
catalogue of named sizes or a custom size, finite, and within
`PageBounds`: `maxEdge` is 4096 points; `minEdge` is derived from `ZoomCap`
so that no page fits wider than the runtime can zoom. Both are constants
in code, not fields in the file. After creation it changes in two ways:
asset paper or a template of another size applied to an empty page, and a
rotation, which swaps the two edges. A page with ink or layers is never
resized any other way. Page space has its origin top-left, y down, in
logical points.
Ink outside the page rectangle is kept, never clipped. Pan, zoom, view
frames, and the tool are never saved, but for a board's camera, which is in
the view state, because a board has no page to come back to (decided
2026-12-18).

**A page is rotated whole, by quarter turns.** Its paper, its ink and its
layers go round together, a locked layer among them, since it is the page
that moves and not the layer. Ink, images, PDF clippings, tape, sticky
notes and tables take the rotation in their transforms, shapes among them, and an
arrow's ends go with them. Text, links and notes stay upright, their
middles where the rotation takes them, moved in from an edge they would
cross. Paper takes it from the page: the record's size is the page's as it
is shown, and `rotation`, 90, 180 or 270 degrees clockwise and absent for
none, says how the paper lies on it, its template unchanged. Everything that draws a page reads the
one record, so the canvas, a thumbnail, a cover and an export agree. Paper
chosen for a rotated page lies upright on it. A page made at another's size
takes that page's size as its paper lies upright, and a duplicate keeps the
rotation. `rotation` joins the record under the number it has, as `raised`
joined a layer: a page written before it has no such field and was never
rotated (the maintainer, 2026-12-22: "rotate page, of course, have stuff
like that").

**Transforms.** Image, PDF, tape, sticky note, shape and page layers carry an affine transform from the
unit square into page space. It must be finite, have `|det| > 1e-9`, and
translate by no more than twice a board's reach, 131,072 points. A table's takes
its own points into page space, since its size is its rows' and its columns'. Link and text layers carry the
identity transform and a rect in page space, and an arrow the identity and
its two ends. A layer's placement is the
one it carries, the transform or the unit square mapped onto the rect, and
`Layer` says which; the canvas hit-tests and frames every kind by that
placement and derives none of its own (thermo-canvas-08).

**Layers share a selection frame and edit commands.** A tap with the
lasso tool selects the topmost layer under it. An unlocked image also
answers a finger tap with a drawing tool active, and so does an open sticky
note and a table. A finger press on an
image opens its menu, with Unlock alone when it is locked; a press on
typed text, a strip of tape, a sticky note or a table picks it up the same way,
whichever tool is in hand, because
nothing else shows where a text can be held. A lasso region takes every unlocked layer it overlaps, together with
its ink. Delete reports
`layerDeleteRequested` and lock `layerLockRequested`, and each is answered
as it is for an image. One of the assistant's notes is the one exception:
its menu is Keep as Text, which reports `noteKeepRequested`, and Dismiss,
which is its delete, and it has no lock, because a note is not the
person's to keep in place until it is kept. What differs by kind is what a drag of the frame
may do, below. The reason is the first flow: a text box or a link placed
in the wrong spot could be neither moved nor deleted, and a text box could
only be removed by emptying it (decided R2-09).

**A rect-placed layer moves as one piece when dragged by its own frame.** A link or a text box selected with the lasso moves as one
piece: its frame shows no corner handle and no rotate knob, and the drag's
one report is `layerMoved` with the rect's new origin. The notebook moves
the rect to that origin at the size it had, recorded as any layer edit is,
one entry on the stack, refused for a locked layer as a transform is, and
the composite that follows restates the rect through its layer list. The
frame never rotates one: its transform is the identity, which
`validated()` requires, and a rotated rect has none. The frame never
resizes one: a link's rect is set when the link is placed, and a move is
the only edit it has; a text box resized would reflow its words, and R2-09
decided a move, not a reflow, so the frame offers no handle for it and
`layerMoved` carries nothing it could use. A region resize scales upright rects and their text together. A text
box reflows inside its text session: it is as wide as its words, up to the
page's margin, until a handle on either side is dragged, which wraps the
words at the size they are and stops at the longest of them; it is always
as tall as they are, and it moves up rather than run off the page's foot.
The commit carries the whole rect through `textEditingEnded`, which the
notebook stores with the words. So reflowing needs no mode of its own, and
scaling stays the lasso's. The draft is the session's until it ends (*Custody*), so the
size is the session's to change and never the frame's (decided R2-09;
round-three call: text and links never rotate; critique C14;
simple-data-03, policy-06).

**Text is typed three ways, and each text keeps the one it was typed in.**
The text tool's menu picks the way, the palette keeps it, and it decides
only what a new text is.

- *Where you tap.* The caret goes on the ruled line that was tapped, with no
  box round it, lined up with a text beside it when one is near.
- *Down the page.* The page has one column of text between its margins, and
  a tap anywhere goes to it. Typing in it moves what is below on the page:
  ink in whole drawings, strokes that overlap in height together, and every
  unlocked layer. Nothing leaves the page. What reaches its edge stops
  there, and the text goes on to the next page rather than over it. What
  no longer fits goes to the head of the next page's column, on a new page
  after the last, and the caret goes with it. The session on a page holds
  what it moved, so one undo puts back the words and the drawings; the page
  the words ran on to has an entry of its own.
- *Markdown.* What was typed is what is kept, marks included, and the marks
  are read when it is drawn. They show on the caret's line and nowhere else.

A font, a size and a color belong to words in all three, Markdown's
included, down to one word: Markdown says what is a heading and what is
bold, and never what face it is in. Every way takes lists, checklists,
headings and quotes, as marks or from the bar over the keyboard, and a
checklist's circle is ticked by a tap on the page. A heading is its size
and weight in the words themselves, so it can be changed like any others;
a list's mark is drawn beside its words and is never one of them.

**Words can have a color behind them, and an address they open.** Both
belong to the words, down to one, and stay with them through a change of
font, size or color; the next text begins with neither. The bar's Highlight
puts yellow behind the words selected and takes any color off them. Markdown
says a highlight with its marks. An address is a web page's or an email's
and nothing else, because a file from anywhere can hold one and a tap
follows it: a run with any other is refused. Linked words are underlined. A
finger's tap on them with a pen or an eraser in hand opens the address
outside the app; the Pencil's is ink, and the text tool's edits the words.
What is typed inside a link is the link, and what is typed after it is not.
The words a person selects are given an address, another one, or none from
the bar's Link; an address copied and pasted over them does the same; and
Insert's Link, given an address, puts words that open it in a text box of
their own. Each is one undo. They come with a GoodNotes notebook as well,
whose text had both and lost them on the way in ("why not?", the maintainer,
2026-12-22).

**The date is typed words.** Insert writes the date and the time in a text
box like any other, in the text tool's style, as one entry, and nothing on
the page remembers it was a date: it is edited, moved, searched and undone
as words are. It goes in the first clear place from the top of the part of
the page on the screen, on a rule where the paper has them, or in the middle
of that part when nothing in it is clear, and it is selected there, whatever
tool is in hand. It is written in the words, the order and the clock of the
iPad's region and language, except for the one way that is the same
everywhere, 2026-12-22. Nothing is typed on a whiteboard, so it offers no
date.

**Writing puts down what is picked up.** A stroke of a pen or an eraser
beside a selected picture or text takes the selection's frame down as it
begins, and is ink. A lasso's selection does the same, but for the one
circle to select makes, whose first touch outside only puts it down.

A finger's double tap with a pen or an eraser in hand types there and leaves
the tool in hand: a tap away, or the Pencil beside it, goes back to drawing.
The person can have it fit the page instead, or do nothing. On a whiteboard
it types nothing.
The first tap never waits for a second.

A font is kept by name. One this iPad lacks is drawn in the system face and
stays named, so it is right again where it is installed.

**Fonts are the iPad's, and a notebook only names them.** A person adds one
from Google Fonts or from a file of their own, and it can be typed in at
once. Its files are no part of the library: they aren't in a notebook, a
`.spud`, a backup or a sync, so another iPad draws the words in the system
face, says the font isn't there where the font is shown, and offers it when
Google has it. Nothing is ever got unasked. A font taken out of the app
leaves its words named the same way. When one comes or goes every page is
drawn again and nothing is edited: no page is marked changed, and no word is
read again for the search (the maintainer, 2026-12-22: "I think the notes app
should be able to also install fonts into the system. and let users be able
to browse google fonts to download").

**A font file is somebody else's bytes.** Whether from Google or from Files,
it is at most 64 MB, has a TrueType or OpenType font's own structure with
every table inside the file, and is read by CoreText from memory and found to
have names a person can choose, before it is written or registered. One that
fails any of that is refused in words. Two files of one family are one font.
A font the iPad has already, by its PostScript name, is not kept twice. A
font's files are written first and its record last, so one cut off partway is
no font, and the next launch clears it away.

**What Google is told is which font, and never by whom or for what.** The
list of its fonts is in the app, made by `Tools/fonts/list`, so finding one
in it is asked of no one. Google is asked for a font as its row is shown in
that list, as its own page is opened, and when a person gets it, and at no
other time: not for a font words name and the iPad lacks, until it is asked
for, nor for one the app has. Two hosts are asked, over https, and no other:
`fonts.googleapis.com` where a font's file is, by the font's name, its styles
and, for a preview, a set of letters; and `fonts.gstatic.com` for the file.
The letters are the app's own: in a row the font's name and a fixed sentence
of the script it is for, on its page a fixed alphabet. They are never what a
person types there, which the preview draws on the iPad. A request carries no
cookie, no key, no identifier and nothing of a notebook, names the app and
nothing more of itself, and says English whatever the person reads. Google
sees the address on the internet it came from, as any server does. Getting a
font asks for the styles typed text has, regular, bold and the italic of
each, whole. A preview is drawn with from memory, never registered and never
written.

**Install on iPad is the person's to do, and the app says so first.** CoreText
installs for other apps only fonts in an app's bundle, so the way there is a
configuration profile with the font in it, which iPadOS takes only from a
browser and only installs once the person agrees in the Settings app. The
app says what will be asked and where to tap before it starts, and how to
remove it. The profile holds the font and no other setting, is not signed,
and goes from the app to a Safari page inside it over 127.0.0.1: the door
opens when Download is tapped and closes with the page. It is offered on a
font's own page and is never part of getting one.

The reasons are the maintainer's: of three designs mocked for it,
"we should implement all 3 and also fonts should still be customizable"
(decided 2026-12-22).

**An image moves with its selection.** The corners scale proportionally
about the opposite corner. Round side handles stretch one dimension
about the opposite edge. A wide target below the image rotates it about
its center. A move starts inside the image's rectangle.

**A crop keeps the whole photo.** An image layer may carry a `crop`: the part
of the photo that is seen, in the photo's own pixels, and how many quarter
turns it is shown after. The asset is never cut, so cropping again starts
from the whole photo and gives back what was hidden, and a crop is a change
to the layer alone, one entry on the undo stack. The layer's transform puts
what is seen on the page. A crop leaves what is still seen where it was, at
its size. A turn goes round the middle of what is kept, so turning back puts
it back, and a photo turned until it no longer fits the page is made smaller
until it does and moved in from an edge it would cross. A crop of the whole
photo the way it came is no crop, and none is written.

Crop is offered for one unlocked photo, wherever Remove background is, and a
lasso round one photo and nothing else offers both, and Lock, as a tap on it
does. It shows the photo lifted off the page and level, however it lies there,
with a box to drag by its corners, its sides or its middle, held to a square,
to 4 by 3 or to the page's own shape if asked, and Page is not offered on a
board, which has none. Cancel puts back what was. Remove background cuts out
the whole photo and keeps its crop.

What is sent is what is seen. A picture for another app, a PDF, a picture of
the page, a GoodNotes file, a thumbnail and what Ask is shown hold nothing
that was cropped away, and search reads none of it. The notebook itself holds
the whole photo, and so do its `.spud`, a backup, and a copy pasted back into
TuberNotes, which can each be cropped again (decided 2026-12-23, with the
drawing the maintainer approved).

**A handle answers what the hand meant.** A finger takes a handle from 44
points away and the Pencil from 24, past the page's edge as well; further
out the Pencil writes. Where several are in reach, the way the drag goes
decides with how near each is: a corner is pulled along its diagonal, a side
straight out, the rotate control round the middle. Inside the box a drag
that isn't clearly at a handle moves the selection. A tap that just misses a
handle does nothing. The toolbar never covers the rotate control (the
maintainer, 2026-12-22: "the touch targets are still not large enough", and
"intelligent touch targets that can determine the intent and refuse stray
taps").

**What is selected moves as it is dragged.** While a drag of any selection
is in flight, by an object's own frame, a lasso's outline or its resize
frame, the canvas draws the selection's layers where the drag has them,
between the same lower and upper layers and in the same place in the ink.
Layers selected with others lying between them move as one, at the topmost
one's place, until they are let go. The notebook holds the final placement
and renders a fresh composite, which takes over from the preview. The
preview is transient and adds no history entry. The reason is that ink
followed the hand while the images and text selected with it stayed behind
until the lift.

**A selection can't be left where it can't be seen.** A drag stops with a
quarter of the selection still on its page each way, and never less than 24
points of it. What is past the edge already may always be brought back. A
drag the system takes away, for a call or a gesture of its own, is nobody
letting go: what was carried, sized, turned or drawn goes back to how it
was, and nothing is recorded (the sweep of 2026-12-23).

**A selection moves without a drag too.** An arrow key moves it a point of the
screen, and with Shift ten; VoiceOver has Move up, down, left and right on
the frame, by ten. Both stop where a drag does. One after another, on the
same selection with nothing done between, they are one history entry
(the sweep of 2026-12-23).

**Every layer carries `locked`.** A locked layer renders and exports like
any other; it refuses a transform, a move and a delete, and says so. A
locked text box refuses its text session too: under the text tool a tap on
it is nothing, as a tap on a link is, and the notebook opens no session on
a locked layer however it is asked, answering the request with
`endTextEditing` alone, the one way a session closes, so the runtime's
wait ends with no box up. The reason is that the session is where a text
box's words, place and size change, and where an emptied box is removed,
each a change the lock exists to refuse; a session that opened and refused
them all would take typing it could not keep. The lock is one entry on the
stack, so Unlock or an Undo of the lock is the way back. An image offers
Unlock on a finger press; other layers offer it in their selection menu
(decided R2-09).

**Tape hides what is under it until it is tapped.** A strip is a `tape`
layer above everything on the page as it is made. It comes in three colors of
its own, which the toolbar shows while the tape is in hand, and in any color
of a palette. The
tape tool lays one where it is dragged, a line of the page's paper tall and as
many more as the drag goes down, and it is there from the first move and for
good at the lift. It is placed as a picture is: the lasso selects it, moves,
stretches and turns it, copies, locks and deletes it, and an eraser does
nothing to it.

A tap lifts a strip, which leaves its outline and a pale wash over what it
hid, and a tap puts it back. A lift changes nothing in the notebook. It is
how the page is looked at, like a zoom: not saved, not undone, and over when
the notebook closes, so every answer is hidden again when it is next opened.
So a notebook open to read only has it too: there every tap on a strip does
it, a finger's or the Pencil's, and the button for all of them is up on a page
with tape, since going over answers is what such a notebook is open for.
With the tape in hand the Pencil's tap and a finger's both do it. With any
other tool a finger's does, and the Pencil's never: it writes, erases or
selects on a strip as it does beside one, and a hand resting beside the
Pencil lifts nothing. The text tool's tap does it too, by either, so nothing
is typed under a strip that is down; on a lifted one it opens the text that
is there, if any is. What is written over tape is the page's
own ink above it, and stays where it is when the strip is lifted or moved.
Every strip on the page being read is lifted or put back at once from a
button that is up only while the tape is in hand and the page has some, and
from the menus.

Tape hides an answer from the person who put it there, and from nothing
else. A thumbnail and a cover draw every strip down, whatever is lifted,
since one that gives the answer away defeats it, and so do a PDF, a picture
and every other export, which are the page as it is kept. Search, Find and
Ask read what is under it: the words are the person's, a search that could
not find them would look broken, and a question about an answer needs the
answer. Find marks the place and lifts nothing (decided 2026-12-23, with
the drawing the maintainer approved).

**A sticky note holds what is written on it.** A note is a `sticky` layer: a
piece of paper in one of five colors, put above everything on the page from
Insert. It has a size of its own, in points, and its transform puts that on
the page. On a dark page its paper is a dark mix of its color, so light ink
reads on it. What is typed on it is in the layer. Ink written on it is ink of the
page like any other to the canvas, the erasers, the lasso and undo, and is
*held* by the note: the stroke names it, and has a transform on the note's own
paper beside the one on the page. The one on the note is what is kept, and
the page's is worked out from it and the note's placement, so moving, turning
or resizing a note is one write whatever is on it, and carries its ink
exactly. In the space a held stroke is filed under its note, as an erase is
under its stroke (`Docs/Format.md`), so what is deleted, brought back or
moved to another page is the note with what is on it, and when two iPads'
work meets, writing on a note that was moved elsewhere is on the note.

A note always has a time in the page's order, one sent to the back too,
since writing on it must lie on its paper. The ink it holds is drawn at the
note's place in that order and not at each stroke's own: over the note, and
under whatever lies over the note, at rest and while either is dragged.

Where a stroke begins says whose it is. One begun on an open note, or a fill
tapped on one, is held by the topmost there, whole, however far past its edge
it goes; one begun beside it is the page's, however far onto it. Nothing is
cut at an edge. A stroke that runs from a note onto something lying over it is
the page's, on top of both, or part of it would be out of sight as the Pencil
lifts. Ink the lasso moves, pastes or duplicates is taken by the note
its middle comes to rest on, all of it or none, and let go by the one it
leaves. A note under something, a picture or a strip that is down, does not
take what is written there. A lock keeps a note where it is and as it is:
it doesn't move, fold or take typing. It is still written on, as the page
under a locked picture is, and one that was folded still opens. A note
holds ink and typed words and no layer: a note put on a note lies on it, and
stays when that is moved.

Whatever is done to a note is done to all that is on it: move, resize, turn,
duplicate, copy, front, back, delete, fold. A corner makes the note and its
writing larger or smaller together. A side makes the paper longer or shorter,
and the writing stays where it is. Its color is its paper's, and leaves its
ink alone. Typing starts from its toolbar, or a tap with the text tool, wraps
to the paper, and makes a note taller that has no room left. Folded, a note
is an upright strip as wide as its paper and as tall as a line, with its first
words, or the first line written on it drawn small. It only moves, and its ink
is with it and out of reach of every tool. That is kept, and undone, since it
is how the page is left. A finger's tap opens it whatever is in hand, and the
Pencil's does with a tool that leaves no mark. The paper opens first and the
notebook is told as it comes to rest, or at once if the Pencil comes down
before that; a page that goes in the middle of it keeps the note folded.
A notebook open to read only opens and folds none, since that is kept.

The Pencil writes on a selected note, and puts its frame down; a finger moves
it. With the lasso both move it. A loop drawn wholly on a note is about what
is on it, and takes the note only when it takes nothing else. One drawn round
a note and nothing else is the note picked up, as a tap picks it up. Clear page
takes notes with what is on them (decided 2026-12-23, with the drawing the
maintainer approved).

**A table holds what is in its cells.** A `table` layer is rows and columns, one
of each at the least, put above everything from Insert, each column with a width
and each row with a height in the table's own points, which its transform puts
on the page. A row or a column may have a color, a column says which side its
words keep to, and the first row may be a header. A cell has typed words, or
writing, or both, or nothing, and nothing is kept for one that has nothing. A
table's paper is the page's, by day or by night, and covers what is under it as
a sticky note's does.

*Writing is its cell's.* A cell holds ink exactly as a note does (*A sticky note
holds what is written on it*): the stroke names the row and the column and has a
place in the cell's own points, from the cell's top left corner, and where it is
on the page is worked out. So a wider column, a row added above, a row moved and
a table turned each change one thing and carry the writing with them. In the
space a row, a column and a cell with something in it are objects of their own
(`Docs/Format.md`), so that a row added on one iPad and words typed on another
are both there when the two meet, and so are two rows added in one place. A cell
is found by its row and its column, so what two iPads write in one empty cell is
in one cell. Rows and columns that one has deleted are deleted, whatever the
other wrote in them, and undo brings both back. A table the two have left with
no row or no column is gone.

*Which cell.* A stroke is in the cell that most of its points are in, whole, on
whichever side of a line the rest of it lies: a tail that hangs into the row
below is the row's it was written in. When most of it is off the table it is the
page's. A tie is the cell's it began in. A fill is in the cell that was tapped.
This is not a note's rule, which goes by where a stroke begins, because a cell
is no larger than a word and a word is often begun over a line. Ink the lasso
moves, pastes or duplicates onto a table goes stroke by stroke to the cell each
is in then. Something lying over a table keeps what is written there from it, as
it does from a note.

*A row makes room.* A row is never shorter than its words, and grows as they are
typed. Writing that comes to a row's foot makes it taller, by a line, once the
Pencil has been up for 0.4 seconds, as the zoom window waits, so nothing moves
while a word is being written, and what is being written in never moves at all:
the rows beneath do, with what is in them. That is part of the edit that wrote
the stroke, and one undo takes both. A row a person has made shorter than its
writing stays that way until something more is written in it.

*A row or a column deleted goes with what is in it*, words and writing, and one
undo brings all of it back. Writing is never left behind on the page or moved
next door. Deleting the last row or the last column deletes the table.

Tapped, as a note is, a table has its frame, a grip over each column and beside
each row, and a bar under it that adds a row, and none of that is there
otherwise. A grip tapped is its row or column selected, whose own bar adds one
on either side, colors, fits and deletes it; dragged, it moves it. A line
dragged is the column before it wider or the row above it taller, and the rest
moves along: nothing else changes its size. A corner makes all of the table
larger or smaller with its writing. A tap in a cell of a table already tapped, or
with the text tool, types there. The Pencil writes on a table that is selected
and puts its frame down. With no person's hand on one, no control of it shows.

A new column is as wide as the one beside it, or as the room left on the page
where that is less, down to 60 points. A table may be wider or taller than its page: the
page's edge cuts what is drawn, as it cuts a photo, and nothing is lost. *Fit to
the page* makes its columns narrower, all by one part, and leaves the writing
its size. Nothing narrows a table by itself.

A lock keeps a table where it is and as it is, rows and columns too, and it can
be written on, as a locked note can, without its rows growing. Everything done
to a table is done to all that is in it: move, turn, duplicate, copy, front,
back, delete. A loop drawn wholly on a table is about what is in it, and takes
the table only when it takes nothing else. A table on a board is written in and
not typed in, as a sticky note there is.

A task's words are in one cell, and its circle with them: words taken out of it
are no part of the task. A checklist typed in a cell is on Home with the others.

Copied for another app a table is its words, a row on a line and its cells
between tabs, the same as a table in HTML, and a picture of it as it looks.
Handwriting is read for that after the picture is there, and the words are put
beside it if nothing else has been copied since. There is no sorting: nothing
drawn asks for it (decided 2026-12-23, with the drawing the maintainer
approved).

**A shape is a thing with words in it.** A `shape` layer is a box, a rounded
box, an oval, a diamond, a triangle, a parallelogram, a hexagon or a star, of
a size of its own in points that its transform puts on the page. It has a
border, solid, dashed or dotted, and a fill or none, and its words lie in its
middle, set to its width; one with no room for them is made taller. A new one
goes above everything, in the clear place nearest the middle of the screen,
and is selected. A corner reshapes it: its words, its border and the round of
its corners keep their size. A selection made larger with others makes all of
it larger, as it does a sticky note. On a dark page its border and its words
are turned as ink's are. Its fill is not: the night twin of a pale color is all
but black, a hole in the paper, so each of the six has a color of its own there,
a little lighter than the night paper and still told from the other five.

A shape holds no ink. What is written over one is the page's own ink above it
and stays where it is when the shape moves: it lies on a sticky note the same
way, since a note holds no layer. One with no fill is seen through and touched
through: a tap in its middle takes whatever else is there first, and a lasso
drawn inside any shape is about what is inside, and takes the shape only when
it takes nothing else.

**What the hand drew stays ink.** A stroke that a hold straightened into a box
is a stroke: it is erased, recolored and lassoed as ink, holds no words and
has no sides for an arrow. Nothing turns it into a shape by itself. When one
stroke drawn round a box, an oval, a diamond, a triangle or a hexagon is all
that is selected, the selection's menu has *Turn into a shape*, which puts a
shape of its form, place and color, with nothing in it, where the stroke was,
as one step; that is where drawing and the shapes tab meet.

**An arrow stays on what it points at.** An `arrow` layer has two ends, each
on a side of a shape on its page or loose, and a route between them, straight,
curved or stepped, with a head at its end or at both. It carries no transform:
its ends are points of the page, and the way it goes is worked out from them
and drawn, never kept. An end on a shape names the shape and the side, and has
the point and the way out of the shape there beside them, so that any one
layer can be drawn alone. After every edit of a page's layers each end is put
where its side is now (`[Layer].joined`), in the same step as the edit, so one
undo takes back both; while a shape is dragged its arrows are drawn following
it, and the notebook hears of the lift alone. Words on an arrow lie on its
middle, with the line broken round them.

An arrow is made by dragging from the dot on a side of a selected shape, or
from the shapes to choose from, with both ends loose. Dropped on another shape
it takes the side nearest the drop; dropped anywhere else its end is loose
there. Dragging an end does the same again. An end that is on a shape goes
where the shape goes and nowhere else: an arrow dragged by its line moves only
when both its ends are loose, and in a selection each loose end moves with it.
What becomes of an arrow:

- *Its shape is deleted, or cut away:* the arrow stays, and that end is let go
  where it was. Deleting a shape is no reason to lose the words on its arrows,
  and the undo joins them again.
- *Copied, or moved to another page or notebook:* an end whose shape goes with
  it is on the shape's copy, and an end whose shape does not is loose. A
  duplicated page, a copied document, `.spud` and a backup hold every shape,
  so nothing is let go.
- *Erased:* no eraser touches a shape or an arrow, as none touches a picture.
  They are deleted.
- *Its shape is locked:* it can be joined and is followed, since the arrow is
  what changes. A locked arrow still follows its shapes, or it would point at
  nothing.
- *Its shape is gone when two iPads' work meets:* the end is drawn where it
  was last, and the next edit of the page lets it go.

A tap on a shape or an arrow with the lasso opens its card at the foot of the
page, or at its head when what was tapped is at the foot: a shape's has its
fill, its border and how the next arrow drawn from it goes, and an arrow's its
color, its line and its route. The card is there for nothing else. It moves
nothing as it comes, and the page may be scrolled clear of it, even at its
fit, so that whatever is under it can be reached. The page goes back to its
rest when the card has gone and no hand has been on the page for 0.4 seconds,
as nothing moves under a hand. A shape's text and an arrow's are typed on a
page and not on a board, as a sticky note's are.

**Assets** are immutable. An asset is written at import, before any layer
refers to it, and is limited to 256 MB and 16384 pixels on an edge; an
import past the limit is refused with the limit in megabytes. Images are
converted to HEIC at import; PDFs are stored as received. The limit is
independent of the renderer's asset cache, which stays at 48 MB: an asset
larger than the cache is read again for each render, a cost accepted for
the page turns of a big PDF (decided R2-10, I6).

**An asset is read mapped, never copied into memory.** `readAsset` hands
back the file's bytes mapped, through `PosixFileSystem`, so a 256 MB PDF
is never 256 MB of heap for each composite, thumbnail and export page
that opens it. A mapping is safe because an asset file is written once
and never rewritten in place, so a mapping never sees its bytes change,
and the unlink a notebook deleted for good runs leaves a live mapping
valid. Every asset is mapped, not only one
larger than the cache: `TNFormat` does not know the renderer's bound, and
one rule with no threshold is as safe as one with (decided R2-10; critique
C8).

**A recording is the document's, and a patch of its own.** Audio recorded
into a notebook or a whiteboard is an object under it, of kind `recording`,
and an asset beside its others. It goes where the document goes: into its
copies, a backup and a sync, and it goes when the document is deleted for
good. What it holds is when each stretch of it began, to the millisecond,
since a pause leaves no silence in the audio; a name, once it has one; and
its transcript, written once as a whole and never a line at a time. It is
not the notebook's to save. `SpaceStore` commits it when it ends, whether
or not the document is still open, and neither the page's undo nor its
save knows of it. While it is made it is a file in `Recording/` that plays
to wherever a crash cuts it off, with a note of it in the space's local
table, and the next launch keeps what is there. One that can't be saved,
for want of room, stays there until it can, and no other is made over it
(the maintainer,
2026-12-22: recording "with automatic transcription", then "start
transcription").

**One recording is made at a time, and it is always in sight.** It goes on
while pages turn, while another document is open and while another app is in
front, and the whole time a capsule over every screen says so and stops it.
A call pauses it. Nothing listens before the person taps Record. Words are
read on the iPad by the system's recognizer; no audio and no transcript is
sent anywhere to be read. A recording is kept whether or not its words
could be.

**Refuse at the narrowest scope, and say why.** A bad page record refuses
the notebook, because the records are its index. Ink the engine refuses,
a missing paper asset, or a bad layer refuses that page only. On a board
it refuses that board only, and so does a tile whose cell does not read or
whose identity is not the one its cell derives; the other boards open. A
board shown short of a tile would take ink over what it is not showing. A bad board record refuses the whiteboard, as a page's
does its notebook. A page with a refused layer is shown as a
placeholder that names the fault and cannot be edited. The only way out is
the user removing that layer. Nothing is dropped, adapted, or written back
unread. In the library the scope is the item a record describes (*An
unreadable record refuses only the item it describes*).

**`nil` is not an answer.** A notebook the space does not hold is an
error, and nothing else is optional. A replacement this contract makes by
name is the view state: one that is missing, one that does not decode,
and one that names a page the index does not hold each mean the first
page. It is this device's alone, kept outside the log, and disposable: it
records which page was showing and nothing the notebook depends on, so a
bad one costs a page turn, where refusing the notebook over it would
refuse the whole for a value whose loss costs nothing. A stale one is
ordinary, not damage: the pages land on the save's clock and the view a
second after the turn (*One save*), so a process that dies between the
two leaves a view naming a page the index no longer holds (contract-12).
A whiteboard's view state is replaced the same way: missing, not decoding,
a camera that is no place on a board, or a board the whiteboard does not
hold each mean the first board, its middle, at 100%.

## One save

```
plan       validate every page's write; read the ink back through the
           engine; no write. A page whose write is refused leaves this
           save and is reported refused.
commit     one patch in the notebook's scope, in one SQLite transaction:
           the index's changes if it changed, naming only pages the
           space holds once the patch lands; then each planned page's
           ink and layers
report     which pages were refused, and which intended pages the index
           written left out. Nothing the space holds is deleted.
```

- **A save writes only what changed.** A field set to the value it holds
  is no set, and a save with nothing to set makes no patch. The index's
  changes are made only when order, paper, geometry, a page bookmark, a side
  tab, a page's tags, the page trash, or the notebook's own page appearance changed.
- **A board's tiles are saved as one diff.** A move takes a stroke from one
  tile to another, so every tile a move touched is dirty and all the dirty
  tiles of a save are read against the space together: a stroke any of them
  wants never dies, whichever comes first. Tiles a stroke moves between are
  written together or not at all. With one refused, the other is left as it
  was and stays dirty, and the stroke is where it was. Diffed alone, the
  tile a stroke left would kill the stroke the other brings in, and it
  would land dead. A board's
  layers are objects under it as a page's are, and go in the same patch. A
  board whose layers are refused keeps its tiles as they were too.
- **A save lands whole or not at all.** The patch is one transaction,
  with `synchronous=FULL`: a process that dies mid-save leaves the space
  at the save before, and there is no phase to order and no file half
  written for an open to find.
- **An index written without a page this pass tried to save is not the
  saved index.** The index a save writes names only the pages the space
  holds once its patch lands, so a new page whose write was refused at
  plan is left out, and the report says which. A refused page the space
  already holds stays in that index: the page is still dirty, and a later
  pass lands its content under an index that already names it. The
  notebook advances `savedIndexSeq` only for an index that left out none
  of the pages the pass captured. After any other index the index stays
  ahead of its saved counter, the notebook stays dirty, and the next pass
  writes the index again, so the page is named by the first index written
  with it. Only captured pages count. A page the notebook holds as a
  placeholder is never captured, so it neither keeps the index owed nor
  blocks a clean close, and a placeholder is never left out of the index:
  the space holds it (*Refuse at the narrowest scope*: nothing is
  dropped). The reason is the retry. The page left out stays dirty and
  lands on a later pass; had the partial index counted as saved, that
  pass would carry `indexChanged: false`, the page would commit and go
  clean, close would report clean, and the reopened notebook would list
  neither the page nor its ink (decided I2; contract-03, durability-01).
- **Only deleting a notebook for good removes what it holds.** Open, save
  and close delete nothing: a page or a layer taken out dies in the log
  and an undo brings it back, ink and assets with it, so nothing an open
  notebook can restore is ever gone. Deleting for good, from the trash,
  drops the notebook's scope, every patch and what they won, its view
  state and its asset directory, in that order. An import that is refused
  or stopped takes back in the same way the notebook it was making, which
  no entry ever named. Every folder and entry deleted with it is marked in
  the library's own scope, which is how another iPad knows. The marks come
  first, all in one patch, so the trash is empty at once however much was
  in it, and what the notebooks held goes after, some at a time. Which are
  still to go is written down on this device before the marks, and the next
  launch goes on where a closed app stopped. Once they went one by one,
  each looking through the whole library, before the folder they were in was
  marked: emptying a big import out of the trash took minutes, showed
  nothing, and began again when the app was closed. The space is never
  compacted: the log of a notebook not deleted only grows (decided M3 S1;
  the space has no compaction yet).
- **Deleting a recording takes its audio.** It is the one other thing that
  removes what a document holds: the person is asked first and told it
  can't be undone, the object dies, its name and transcript are cleared,
  and its audio file is deleted, here, on the person's other iPads as the
  change reaches them, and in the backup. Audio is large, and a voice
  someone asked to have deleted should be gone.
- **A saved template's artwork is the library's.** It is a copy of its own,
  under `Assets/Templates/`, so deleting the notebook a template came from
  takes nothing from it, and anything that ever clears out unnamed assets
  counts a saved template and an element as naming one. A page made with a template is given
  its own copy, in its notebook, before its paper names it. Deleting a
  template kills its object and removes its artwork unless another saved
  template or an element names it; no page changes.
- **An asset is written before any layer names it,** stage, rename and a
  sync of its directory, and a layer naming an asset that is not there is
  refused at plan. An asset no layer names is ignored, and goes with its
  notebook.
- **The page trash gives a page back.** A page moved to the trash leaves the
  page list, and the notebook still holds it: its ink, unsaved ink
  included, its layers, its paper, its bookmark and the page it followed.
  In the log it is dead like any deleted object, with one field more,
  `trashed`, the time it was moved, and that field is what tells a page in
  the trash from one that is only gone. Restoring clears it and puts the
  page after the one it followed, or, when that one is in the trash too,
  after the one that one followed. Every way the app offers to delete a page
  moves it here; an import that replaces a blank page does not, since there
  was nothing on it. The only page cannot be moved. Nothing empties the
  page trash but deleting the notebook for good, and a duplicate of the
  notebook starts with an empty one (the maintainer, 2026-12-22: "move page
  to trash and stuff").
- **A page carried to another place in the list is an edit**, and one undo puts
  it back after the page it followed, or the nearest before that one that is
  still there. Several picked in the pages sidebar go together, in the order
  they stand in, and into the trash together, one undo for all of them. Every
  page can't go. Its place is the one the pages show while it is in the hand, and
  a drag that ends anywhere else moves nothing (the maintainer, 2026-12-23:
  "theres not really good ui/ux for dragging and rearranging pages"). Carried to
  the notebook in another window, pages are copied there, in the place their slots
  show, and stay where they were; one undo takes them all out. A whiteboard and a
  notebook take none of each other's.
- **The view state** is written one second after a page turn, outside
  the log. It has no version. Whether the notebook is open to read only is
  beside it, and is written as it changes.

Save timing. Capture is synchronous: for every dirty page, the values and
their sequence numbers. Serialization runs once per save in a detached
task at utility priority. The write runs on the store actor. On success,
`savedSeq` advances for each written page. If the store refuses a page, it
stays dirty. If the write fails, the serialized bytes are kept (up to 64
MB across the batch) so the retry does not encode again, and the retry
waits twice as long each time, up to five seconds. Between edits, the save
waits four times the last serialize duration, clamped to 0.5 to 2 seconds,
and never more than five seconds after the first edit. While a save is
running, edits do not schedule another; the finishing save schedules the
next one if anything is still dirty.

After `save` returns, the next `load` returns the same values. A save that
throws is not acknowledged. A process that dies mid-save leaves the space
as the last save left it.

## Undo

Undo belongs to the notebook. There is one stack per notebook of
`HistoryEntry` values: the page, and its revision before and after one
edit, where a revision is the ink, the layer list and, on a page that has
them, its plies.
Every edit of a page's ink or layers records one entry, a committed text
session included, and only when the revision moved; undo applies the
difference. A stroke a hold reshaped is two edits, the stroke as drawn
and then its shape, and records two (*The seam*, `inkChanged`). It survives page turns. An undo restores the
page it happened on, whichever page is showing, and scrolls to it. If that
page has been unloaded, the restore waits as a pending revision and is
adopted when the scroll loads it.

**A pending revision is unsaved work.** The forced save, `flush()`,
settles every pending revision before it judges what is dirty: it reads
the page itself, as a load would, with the revision adopted; then, if the
revision is still parked, it cancels the page's load if one is still in
flight, holds the page ready, and marks it dirty, so the pass that
follows writes the revision. A settled page in the window is pushed to
the runtime as a load pushes it, its composite rendered behind the push,
and its canvas's retire report frees it as any page's does. A settled
page outside the window is held ready and retired, unpushed and without
a composite, as an import's page is: a load would drop its result for a
page out there, and the window holds a snapshot and a composite only for
the pages it shows (*An import pushes only the pages the window shows*).
When that page enters the window it is pushed as any held page entering
is, with its composite rendered then; until then it is a page outside
the window like any other, and `prune()` frees it once the pass has
written it, as it frees any clean page outside the window that was never
pushed. A load that landed during the read adopted the revision itself,
and the settle leaves that page as the load left it. A page that cannot
be read keeps its revision parked, and its own load refuses it, as
before. The read comes before the cancel because the read can fail and
the cancel cannot be undone: a page whose load was in flight, cancelled
first and then not read, would stay marked loading with no task behind
it, and the window restarts only unloaded pages, so it would never load.
A page is dirty by its counter and nothing else (*No dirty flag*), and a
revision parked for a page not in custody moves no counter, so until it
is adopted the notebook reports clean with an undo unsaved. That is what
happened: an undo into a page outside the decoded window, then a close or
a kill before that page's load landed, reported clean and lost the undone
ink, and a page that left the window before its load landed kept the
revision parked for good (decided I2, I6; round-three call: evict page
images outside the window; arch-data-02).

**Undo waits for the stroke.** An undo or redo that arrives while any
canvas has a stroke in flight is ignored, whichever way it came, the top
row's buttons or the system gesture. `EditorBinding` asks the runtime `isStrokeInFlight`
at that moment and touches nothing: the stack is as it was, and the undo
after the stroke lands removes exactly that stroke. An ink report that
arrives while a stroke is in flight runs no gesture: it is a commit
landing under the next stroke, and it is kept as plain ink. So no restore
reaches a canvas mid-stroke, and the canvas traps if one does. The reason
is custody: the stroke under the Pencil is the canvas's until it lifts,
and a restore under it would replace ink the notebook has never seen
(decided I1; card 09 C2).

**Two fingers' tap undoes, and three open the edit menu.** Those are what
they do until the person chooses another of redo, fitting the page or
nothing; the two choices are of one list. A quick tap of two
fingers on the page is the notebook's one undo, as the button is, and a
small label beside the fingers says what it took back and leaves on its own.
With nothing to undo it says so once, and not again until there has been
something. The edit menu, where Redo is, is on three fingers as it comes
(the maintainer, 2026-12-22: "Keep three-finger menu"). Three fingers given
an undo or a redo are refused near the Pencil, and while anything else is
under way, as two are.

Ink comes first, so a doubt is a no. An undo nobody asked for takes writing
away while the person is looking at the next word, and a tap that is missed
is tapped again. `TwoFingerTap` decides it, from the touches alone and what
the canvas says is going on, once the last finger has left. It is a tap only
when

- two fingers and never a third came down, within 0.12 seconds of each other
  and no farther apart than one hand's, and both had left 0.3 seconds after
  the first came down;
- neither slid as far as a scroll begins, and neither was ever wider than a
  fingertip, as the side of a hand is;
- the Pencil was not on the page, or hovering over it, or gone from it for
  less than 0.7 seconds, as the fingers came down and as they left;
- nothing else was under way at either end: a tool use, a scroll, a zoom or
  one springing back, a page turning, a drag or a resize of a selection, a
  text box open or opening, a menu or a popover.

The recognizer is given fingers only, never the Pencil's touches; it never
recognizes, so no gesture waits for it and it stops none; and a finger on a
button of the canvas's own is that button's.

**An export or an insert commits an open text box first.** Before an
export is read, before every insert, a paste and a page added or duplicated
included, and before a page is rotated, cleared, copied or moved to the
trash, `EditorViewModel` tells the runtime
`commitTextEditing`, then does what was asked. The commit sits inside each
editor method, not in the row that calls it, because the navigator
reaches the same methods as the top row. The reason is custody: the draft is `PageCanvasController`'s
until the session ends, so an export read over an open box draws the box
as it was when the session opened; and the session records its entry when
it ends, from the revision it opened on, so an entry recorded under an
open session would sit beneath the session's, whose undo restores that
opening revision: one undo would take the words with the insert and the
next bring back an empty box. So the notebook refuses an insert that
puts something on a page, an image, a link or a paste, when that page's session
is open, however it came to be open: a canvas still opening its box at the commit
has nothing to commit and leaves the session standing, and a text tap
during the insert's own waits opens one after the commit. An image is
refused before its asset is written when the session is already open, so
that refusal publishes nothing, and again at the insert when one opened
during the write. The notebook likewise refuses to duplicate or flatten a
page whose session is open, because the copy, or the flattened image,
would hold the box without the words the session ends with. The rest
put nothing on the page whose session it is and are not refused on the
session's account (decided R2-08; policy-03, deepen-editor-01).

The canvas hands the responder chain a `FilteringUndoManager`, from the
runtime, which is the first responder while the page is on screen and
nothing is being typed (*The runtime answers the edit menu*). It records
nothing and undoes nothing itself: any registration a system view makes is dropped,
and the system undo and redo gestures are forwarded as `undoRequested` and
`redoRequested`. The notebook tells the canvas whether undo and redo are
available; the canvas never computes it. A per-canvas undo stack is
forbidden, because it would be a second copy of the ink. While a text box
is being edited, the text view's own undo manager answers the chain for
typing. It dies with the session and holds nothing durable.

The stack is bounded twice: it holds at most 100 entries, and at most 64
MB by the estimate each entry carries, summed when it is recorded. A new
edit evicts the oldest entries past either bound and never the one just
recorded, so an edit larger than the whole bound is still undoable once.
The count bounds ink that came from a canvas, which shares its strokes
with the drawing it was taken from, so a hundred such entries is tens of
megabytes; a drawing the app builds for itself shares nothing, so a
hundred of those would be hundreds of megabytes, and the byte bound is
what holds that. Both are constants in code, not fields in the file
(decided I6; contract-12). Going to a page is navigation, not an edit, and
cannot be undone. Carrying one to another place in the list is an edit, below. What
is done to a page is an edit. Rotating it, clearing it, deleting some kinds
of item from it, moving it to the trash or back, and putting pages in
each record one entry, which one undo takes back whole and one redo does
again. A page in the trash keeps the entries that name it: the undo that
brings it back comes before any of them.

**Undo after a page was put in takes the page.** Putting pages in is adding
one, with a button, by a pull past either end or by typing past the last
page's foot; duplicating; pasting; and bringing in a PDF or a scan. Several at
once are one entry, together and in order, and copies of several go after the
last of them. If it recorded nothing, Undo
after a page added by mistake would take the last stroke instead, on a page
nobody is looking at (the sweep of 2026-12-23). What was written on the
page since is above it on the stack and goes first. Pages that are undone are
gone from the list and are not in the trash, and the reader is taken to the
page they were put beside. One that has had something written beside it that
the stack no longer holds (*My notes are beside the page and never on it*)
goes to the trash instead, so an undo loses no writing. A PDF that took the
place of a notebook's one blank page records nothing, since there is no page
to go back to, and an undo never leaves a notebook without a page.

A paper change is not an edit: it moves
the index, not the revision, records no entry, and cannot be undone,
which is why a PDF page or a photo keeps its paper (*A page whose paper
is an asset keeps it*).

## The edit menu

**The runtime answers the edit menu.** The finger tap it is given to, three
fingers' as it comes, presents a UIKit edit menu with the runtime's available commands.
The menu bar's Edit menu and the keyboard's ⌘Z, ⌘X, ⌘C and ⌘V go to the
first responder, and `PagedCanvasController` is it while the editor's
page is on screen and nothing is being typed. It takes first responder
when it appears in a window, when a tap lands on a page, when a tool use
ends, and when a text box closes, and at none of those while a view that
takes typing holds it: an open text box, or a field of the app's own, the
Ask pane's question among them. It finds the first responder by the one
public route, an action sent to no target, and a first responder that
declines that action is left holding it. Its undo manager is the
`FilteringUndoManager` (*Undo*), so the bar's Undo and Redo are the
notebook's. The runtime and not a page's canvas, because the runtime holds
the filter and knows which page is current, and a canvas leaves the window
with every turn. The reason is the maintainer's: with nothing in the canvas
first responder, the three-finger tap's bar found SwiftUI's responders, and
Paste, and everything beside it, was grayed out (2026-12-18, the edit
menu).

**The menu bar and a key act on what is on the screen.** The menu bar holds
what the app can do from its own menus and bars, by the same code
(`MenuAction`), and the shortcuts are its rows' keys, so iPadOS lists them
while ⌘ is held and the app draws no list. What is done to a selection is in
Edit, where the system's Cut and Copy are. A row that can't be used now is
dimmed and never missing, so a menu keeps its shape. Three things decide
whether one can, asked as its menu opens or its key comes down and kept
nowhere:

- *Who is typing.* A key with no ⌘ acts only when nothing takes typing: a
  letter goes to what is typed in first, and the rows of Page Up and Page
  Down are dimmed. ⌘↩ isn't taken from a field of the app's own. Everything
  else acts, and from a text box open on the page it commits the box, as any
  insert does.
- *What is up.* None acts under a sheet, a menu, a popover or an alert, and
  the tools' and the page's don't while the bars are being arranged.
- *What there is.* A whiteboard has no text tool and no trash; one page has
  no next; a notebook is made only at Home.

The menus are built once and never again: SwiftUI's `Commands` would build
every one as the notebook changed under a stroke. `MenuBar` is the
application's delegate, the one the app has, and is asked for each row
(`validate`).

A tool's letter does what a tap on that tool does, and the tool in hand
already is left alone: no key opens a menu over the page. Delete and Escape
belong to the runtime, which knows what is selected: Delete deletes the
selection, Escape closes an open text box or puts the selection down, and the
arrows move the selection (*A selection moves without a drag too*). Select all,
which is ⌘A, takes what a loop round the whole page would.
Undo, redo, cut, copy, paste and select all are the system's own commands and
are left as they were.

**Copy and Cut take the current page's selection.** Copy is offered
when there is content selected and no tool use is open. Cut also needs
the selection to be deletable. The editor writes the pasteboard from the
notebook's copy. A region with layers is copied together, with the layers'
placements, text styles, and any asset bytes. A directly selected text
box or note is copied as plain text. An ink-only copy holds the engine's
bytes under `com.tubernotes.strokes`, beside a PNG of the strokes alone,
by day, on nothing, at two pixels a point and at most
`maximumLongEdgePixels` on its long edge, for another app to paste. An
image copied on its own also carries its image bytes. Asset reads can
finish after the menu closes. The cut's delete follows a successful
write if the page and selection are still current and editable.

**Paste places what the pasteboard holds on the current page, as one
entry.** Paste is offered when the current page has a canvas, no tool use
is open on any canvas and no text box is opening, and the pasteboard holds
a selection or strokes copied in TuberNotes, an image, or text. The runtime asks the
pasteboard only which kinds it holds, which raises no prompt, and never
reads them. `paste(_:)` reports `pasteRequested` with the place it was asked
for, in page points: the tap the edit menu came up from, or the middle of a
loop drawn round bare paper, while that is on the screen (the sweep of
2026-12-23). A loop round anything says what was taken and not where to
paste. With neither it is the middle of the
part of the page on screen, clamped inside the page, so a
page sprung past its edge still takes the paste at its nearest point. The
part on screen is the part clear of the chrome insets (*The chrome insets
place the page and clip nothing*): a page zoomed under the glass takes the
paste where it can be seen. The
editor reads the pasteboard inside that report, which is the person's
paste, commits an open text box (*An export or an insert commits an open
text box first*), and takes the first available kind among selection, strokes, image, and
text, in that order. A selection keeps its items' relative
placements. Each pasted stroke has a new identity and lies on top of the
page (*Layers and ink share one order*). An image is sized as
an import, at most 60 percent of each page edge. Text is trimmed and
placed in a new box in the text tool's style. Each lands
centred on the point and moved inside the page along an edge it fits, or
centred on the page along an edge it is too big for: that is where a paste
goes, a placement this rule names and not a repair. The notebook records
one entry for each, and pushes strokes as a restore and a layer by its
composite, as any insert is pushed. A paste that arrives while a stroke is
in flight is ignored, as an undo is (*Undo waits for the stroke*). The
pasteboard is input, so strokes the engine refuses, a newer brush's among
them, and text that trims to nothing are refused in words, and nothing
lands.

**Copied strokes belong to no page.** The pasteboard holds the engine's
bytes for the strokes as they were copied, and nothing reads them but a
paste, which mints every stroke a new identity, so the notebook never
holds two strokes under one identity and the copy is not ink in custody
(*Forbidden*). Each pasted layer has a new identity too. A copied asset
stays referenced in its source notebook and is written under a fresh
identity when pasted into another notebook. A plain text paste uses the
text tool's style.

**A copied page pastes as a page.** Copy page writes the page's size, its
rotation, its paper, its ink, its layers and its plies, with the bytes of every asset
they name, under `com.tubernotes.page`, beside a picture of the page for
another app. Paste page, offered only while the pasteboard holds one, adds
it after the current page, under identities minted as any paste's are. The
canvas's own Paste does not offer it: that puts things on a page, and this
adds one.

## Navigation and the window

Settings and the open notebook's menu offer horizontal or vertical
scrolling with Snap or Continuous page turning, for every notebook. Horizontal with Snap is the default. Snap gives each page
one viewport-sized slot along the chosen axis. The view rests on one
page, fitted and centered in the space the chrome leaves clear. A drag
along that axis turns a page at fit or at the relevant edge of a zoomed
page. Away from the edge it pans the page.

Continuous stacks the pages along the chosen axis with a gap. Each page
fits across the clear area and a pinch zooms the strip together. At rest
the page with the largest visible area in the clear viewport is current.
A jump keeps its destination current while visible. The zoom cap still
applies to each page. Changing either setting keeps the current page
and shows it from its start. An open stroke defers the change until it ends.

**A zoomed page can stop at its edge.** Stop at the edge is on by default.
A pan that starts inside a zoomed page stops at its edge in the direction
of scrolling, even with momentum left. A fresh swipe outward from that
edge can turn the page. At the fit, one swipe turns as before. With the
setting off, the viewport can scroll past a page's edge in one gesture.

**A zoomed page can leave room below its last lines.** Room past the end
is on by default. The bottom of a zoomed page can scroll as far as the
middle of the clear viewport. A vertical continuous strip adds that room
below its last page, since the other pages already scroll on. The extra
room changes the allowed offset while panning. Lifting the finger adds no
motion of its own. A scrolling preference saved before these options
has both on.

**The chrome insets place the page and clip nothing.** Both scroll views
run to every edge of the window, so a page zoomed or panned passes under
the glass and is seen through it, and the insets only let each edge of the
page be scrolled clear of the chrome. A change of insets reports nothing:
the page is where it was in the notebook. Insets that
between them would take more than three quarters of the slot's width or
height are scaled down together until they take that much, by name
(`PageFit.insetShare`): a window dragged narrow under an open sidebar is
an ordinary state, not an invalid one, and the page keeps a quarter of
it. The reason is
the maintainer's: zoomed all the way out, the top of the page sat under
the toolbar and could not be reached without zooming in, and a band of
ground reserved for the chrome would have hidden the page from the glass
over it (decided 2026-12-18, the walk through the build; `Docs/Design/Feel.md`,
*The page and the chrome*).

**A docked pane keeps the zoom; the toolbar is made room for only at the
fit.** The insets come in two kinds, and each moves the page by its own
rule (`CanvasRoom`). The room is the bars along the top and the panes
docked at a side, the pages sidebar and the docked Ask pane. When it
changes, the page point in the middle of the old clear area is put in the
middle of the new one, as far as the new insets let it, on the pane's
spring. A pane docking or leaving keeps the zoom what it was, raised only
to the new fit if the room grew past it, so docking a pane slides the page
by half the pane's width and nothing else of it moves. Turning the iPad
fits a page anew that a pane found at its fit, unless it was zoomed since:
the zoom it kept was for the other way up. The bars along the
top changing, as a strip of tabs coming or the other layout, keep a page
at its fit at its fit, and a zoomed page at its zoom. The toolbar's share is where it is
parked. It moves the page only while the page is at its fit, where the
page re-fits clear of the toolbar in its new place, on the toolbar's
landing spring. Zoomed in, the toolbar is glass over the page, and moving
it changes neither the zoom nor the page's place. How much say the toolbar
has in centring a page smaller than the room is all of it at the fit, and
the person's pinch takes it away over the first tenth past the fit and
gives it back on the way out, so neither a pinch nor a docking pane ever
jumps the page by half the toolbar. The reason is the
maintainer's: the canvas should move out of the toolbar's way "whenever the
user is fully zoomed out", so the whole page stays in view, but "if it's
zoomed in, there's no point in moving the canvas around so don't do it"
(decided 2026-12-19).

**Side tabs lie under the page's edge.** They stand at the right edge of the
page, as a binder's do, tucked beneath it: the runtime draws them on the ground,
under every page. So nothing about them is ever over ink. A page zoomed in
covers them as it grows, and so does a page on its way past, and a tab the page
covers takes no touch. They stay where they are while a page moves, which costs
a frame nothing. Where there is room beside the page each has its name across
it. Where there is little, as in portrait, a narrow window, or beside a docked
pane, it is narrow and its name runs down it. A notebook with side tabs keeps
that narrow column clear of the page at the fit, as it does for a toolbar
parked there, which the tabs stand inside; one with none keeps nothing. Where
pages run on sideways as one strip there is no edge between them, so the tabs
stand narrow over the end of the window, and go while the strip is zoomed in.
More than fit in the height scroll, and the one the reader is in is kept in
sight. That one is longer and wears its color whole, and the others are paler,
so it is told by more than color.

A tap on a tab goes to the page it stands at. A tap on the tab of the page being
read, or a hold on any, opens what can be changed about it. A finger may miss a
tab by enough to make it 44 points to the touch, over the page's edge too, but
not a palm beside a writing Pencil, and not where a selection or a text box has
the touch. The Pencil has only the tab itself, off the page: a Pencil on the
page writes, wherever the tabs are.

**Tags stand at the foot of the page's edge.** The tags of the page being read
are small paper labels beside it, at the foot of the column its side tabs are
in, and everything said of side tabs there holds for them: they are drawn on the
ground and never on the page, a page zoomed in covers them, they are touched as
a side tab is, and a notebook with a tag on any page keeps the same narrow
column clear, on every page, so no page is another size than the next. Beside
side tabs they take half the height at the most. The ones there is no room for
are behind one label that says how many, and a tap on that lists them all. A
page with none has nothing there, not even a way to add one: that is in the
document menu, for the drawings' "+ Tag" on every page would be on every page of
every notebook. A board has no edge, so its tags are in the document menu
alone. A tap on a tag lists every page and board that has it.

**The keyboard moves the page only for a caret.** No keyboard resizes the
canvas, insets it or scrolls it: not the Ask composer's, not any other
field's. The one exception is a text box being typed in on the page. When
the docked keyboard would cover it, or it sits closer to the chrome along
the top than `CanvasRoom.comfort`, the page is scrolled up or down, never
sideways, just far enough that the box, or its caret's line where the box
is taller than the room between, sits that far clear, on the keyboard's
own curve, and given back as the keyboard goes. A floating or split
keyboard, and a hardware keyboard's bar, move nothing: the person moves a
floating keyboard out of the way themselves. The editor reads the
window's insets where the keyboard is ignored, so its chrome never takes
the keyboard as an inset either (the maintainer, 2026-12-19: "the ipad
keyboard shouldn't be pushing the canvas out of the way").

**Only a finger or a pointer turns a page; the Pencil never does.** The
paging scroll view's pan takes a direct touch and the indirect pointer, a
trackpad or a mouse, and no other touch type. A `UIScrollView`'s pan takes
the Pencil by default, so a Pencil drag the canvas did not claim, one
that began at a page's edge, or one under the text tool, which turns the
Pencil's recognizer off, turned the page under the Pencil. Inside a page
the same holds: the page's own scroll view pans and zooms by finger and
pointer only, and the Pencil draws. Finger navigates, Pencil writes, which is the design law in
`Docs/Design/Macaron.md` (*The finger never draws. The Pencil never drags
chrome*) at the page (decided M3 S2). A notebook open to read only has no
ink for the Pencil to make, so there the Pencil scrolls, turns pages and taps
as a finger does (*A notebook open to read is not changed*).

A page still sliding when the Pencil comes down is at rest before the first
point is read: the page it landed on takes its place at once, a strip or a
page flung inside its slot stops where it is, and a finger that still holds
the pages keeps them. Read off a moving page, a dot was a line as long as the
page still had to go (found 2026-12-23, a tap just after a page was added).

**The window follows the pages as they move.** The runtime centres its
window on the focus: at rest the current page, under a finger the page
nearest the middle, in a jump the page it goes to, and before the first
layout the page a scroll asked for, so the first window is the opening
page's and never the first page's. Pages within one slot of the focus get
a live canvas, and so does the page two slots ahead the way the pages last
moved; so do those of the page the focus last left while the two are
neighbours, or that page alone when the focus jumped there from further
away: a finger rocking across the middle builds nothing twice, and the
page a jump leaves stays on the screen until the slide. A live page's
canvas is built at once while the pages rest, and while a finger or a
fling moves them only once its slot is within half a slot of the screen;
the rest wait for the pages to land, because a canvas built under a
finger costs the frame it is built in. So a single turn builds nothing
while it moves, a turn that carries on past the next page finds the page
after it drawn, and the canvases are four at rest, and four while the
pages move one way. The decoded window holds every live page and
reaches four slots ahead of the focus, the way the pages last moved, and
two behind, or two either side before they have moved; the runtime reports
it nearest the focus first, and the notebook starts its loads in that
order. The store reads one page at a time, so the notebook sends it two
reads at most, the waiting one the window names nearest its focus next,
and a load the window has left gives up its read unsent: a fling past a
hundred pages does not leave a hundred reads ahead of the page it stops
on. The slot arithmetic is `SlotLayout.window`, and its radii are named
there. Every page has a slot; only the near ones have a canvas, so the
number of canvases does not grow with the notebook. When a canvas leaves
the window it reports its final ink at once and is released. If a stroke
is in progress, the release waits for the stroke to end, and so does the
window's move. A page the runtime holds with no canvas, one only ever a
placeholder in the outer ring, reports `retired` with no ink when the
window leaves it behind, ahead of the window report, so the prune that
report brings sees it.

**The notebook keeps the pages shown last, within a budget.** The notebook
drops content for a page that is outside the window, is clean, and either
has reported `retired`, with its final ink or with none, or was never
pushed to the runtime, but for the ones last in the window whose content
fits `pageCacheBudget` by `Notebook.cachedCost`, its composite's pixels and
three times its strokes' samples, for the samples and the shape the engine
drew from them: those it keeps ready, the page last in the window first,
until a newer one needs the room. The budget is sized to the memory the app
has, read again at every window report rather than once: `cacheShare`, a
half, of what the app could still allocate before the system's limit for
it (`os_proc_available_memory`) were the cache empty, less `cacheMargin`, a
gigabyte the cache never reaches into, which holds the canvases' surfaces
and textures on the GPU, the renderers' caches, the undo history, the ink
being written and a PDF being imported with room over. The simulator has no
limit and stands in half the memory it is given. It happens in
`prune(keeping:)`, which the binding runs on every window report with that
budget, and which tells the runtime with `unload` of each page it drops.
The system's memory pressure cuts it back: a warning cuts the cache to a
quarter of what it holds at once and holds it there until the pressure is
normal again; a critical level lets every kept page go and keeps none
until normal; and the app's memory warning lets every kept page go. When
the app goes to the background, once no scene of it is active, each open
notebook saves, waiting for a save already running, and then lets every
clean kept page go, as at a critical level; the window's pages stay, so the
page on the screen is there when the app comes back, and the budget is read
again at the next window report. The system closes the largest app in the
background first, and a cache sized to the memory left would make this one
the largest: "Empty it" (decided 2026-12-19, the page loading's third
question).

An open notebook on no screen rests: two seconds after another is in front,
its canvases go with their surfaces and textures, it reports an empty
window, and it lets every clean page go, keeping its tab, its undo, its
place and its zoom. The two left last stay ready, while at least 1.5 GB is
left to the app; none does under memory pressure or in the background. One
with something under way in it, or shown to an audience, does not rest, nor
does one with a hand on it. One restored behind another opens at rest. It
wakes as it comes to the front, before it is shown (the maintainer's
recording of 2026-12-24: eighteen open notebooks held 3.8 GB, and the system
closed the app). On a
change of the pages'
appearance, which leaves a kept composite in the wrong colours, it runs
with no budget, and every such page goes. A page dirty, wanted, or not yet
retired is never kept and
never dropped, so the cache holds nothing a save, a canvas or an undo still
needs: an undo into a page it let go loads it back and restores on arrival
(*Undo*). The runtime keeps its snapshot of a kept page, because the
notebook has not unloaded it, so a page turned back to is built at once
from that snapshot and pushed again on entry as any held page is, a push
whose strokes and picture the canvas already holds drawing nothing again;
when the
runtime is told `unload` it forgets the snapshot, and the page comes back
as a placeholder until the notebook pushes its content again. A canvas is
built only from an install, never from a snapshot the notebook has let go,
so a canvas exists only for a page the notebook holds ready. The reason for
that last is the first stroke on a page revisited by a navigator jump:
built over a snapshot while the notebook was still reloading, the canvas
sent ink the notebook could not take (decided I2, card 09 C1; contract-01,
ink-01, durability-03). The reason for the rest is the maintainer's: pages
buffered as they were turned, because the window moved only once a turn
came to rest, so a second swipe before the first landed met a page never
asked for, a jump loaded its page only after sliding past every page
between, and a page turned away from and back to was read, decoded and
rendered again; "as much should be loaded with great performance" (decided
2026-12-19, the page loading). The budget is the memory the app has, not a
number, because "why not use the memory if we have it", and it follows the
pressure, "scale with the amount of memory available and based on memory
pressure" (decided 2026-12-19, the page loading's second walk). It holds
what the round-three call to evict page images outside the window was for:
what a notebook holds stays bounded however long it is, by what the app
can spare.

**A jump slides as it is asked for, and a far one slides one slot.**
`scroll(to:)` names the page it goes to as it begins and moves the window
to it at once, so its pages start loading at the tap, and the pages slide
at once: a page not yet read comes on as its placeholder and draws as it
arrives. The one wait is a canvas built in that turn, for a page the
notebook holds or one Insert has just added, whose first frame, two frames
at most, the slide waits for, because slid on at once it came in as bare
ground before its paper. A finger on the pages takes them from a jump
still waiting. A jump further than `slideReach`, two slots, slides onto
the target from its neighbour on the side it comes from, and a nearer one
slides from where the pages are: a slide across a hundred pages passes
each in a frame, a blur that only ever showed pages loading (decided
2026-12-19, the page loading). The jump waited for its page a quarter of a
second at most before; the maintainer chose to slide at once and sometimes
land on a page still loading: "i would do this" (decided 2026-12-19, the
page loading's second walk).

**An import pushes only the pages the window shows.** A page entering the
window is loaded if the notebook does not hold it, and pushed if it does:
ready with its composite, rendered then if it has none, or refused with
its faults, so a placeholder that comes back says why instead of that it
is loading. The pages an import creates start retired, outside the window
and without a composite, and the import pushes none of them; the window
report that answers its structure push names the ones the runtime shows,
and those are pushed as any page entering the window is. The rest are
dirty, so they are saved and then pruned like any page outside the window,
a page without a composite costing the cache almost nothing.
The reason is a 100-page lecture PDF, which held a full-page bitmap per
page, about 780 MB, for the whole session: its pages were pushed and
rendered at import, and never having had a canvas, never reported
`retired`, so `prune()` never dropped them. This enforces the window bound
stated above and leaves I6's bounds as they are (decided I2, I6, card 09
section 6; round-three call: evict page images outside the window; ink-03,
durability-03, simple-canvas-01, arch-canvas-01, deepen-canvas-01).

**Every tool use ends.** A use is open from the Pencil's touch on the page
to its lift, and its change is reported as the use goes idle: a stroke
the engine kept, ink an eraser took or masked, nothing for a lasso pass
or a pass over bare paper. A cancelled touch ends it too, and whatever the
use did is put back and reported nowhere: a stroke half drawn is not kept.
When nothing can touch the canvas any more, because the runtime left the
window or the app left the foreground, a use still open is cancelled,
after one turn so UIKit's own cancel goes first. Each use carries a
number, and a hop armed for one use ends no other. A tool told to a
canvas while its use is open is held and applied when the use ends, after
its report has left: a use keeps the tool it began with. A use must end
because everything waits on it: installs, composites, window refreshes
and the release of the canvas wait for the use, and *Undo waits for the
stroke*, so a use nothing ended would freeze page turns and undo for the
whole tab (decided I2, card 09 C3; ink-04, tests-hosted-05).

**Each eraser does one thing to ink, at its own size.** The stroke eraser
takes every stroke its circle touches, whole. The standard eraser takes
every point of a line its circle touches, across the line's whole width,
and then a bite past the circle: from each place the circle cut the
line, as much of the line again as the circle's radius, measured along
the line, stopping short where the line runs into other ink, another
stroke or a far part of itself, so what is left ends against what it
crossed. Writing stops at writing and a highlight at highlights, so a
highlight under the words never shortens the bite. It leaves the rest as
pieces with round ends. The precision eraser takes
only what lies inside the path its circle swept and carves the line along
that path's outline, so a pass over a line's edge shaves it and one
through it leaves a gap the eraser's shape. Standard and Precision are
masks the engine draws from, never new strokes: the samples stay as they
were, the canvas carves a cut at each of a pixel's samples and Core
Graphics subtracts the same capsules for a thumbnail or an export, and one
undo puts the whole stroke back. A fill is an area and has no width to be
taken across, so both of those rub it out along the path the circle swept,
as an eraser does crayon, and paint bucket can fill the place again. The
stroke eraser takes a fill whole, as it takes a line, but the lines come
first, because an eraser on a filled area is always on its color and is
nearly always there for what is written on it: a fill goes with the lines
round it, once a pass has taken those that half of its outline runs under,
and by itself when the pass ends having touched color and no line.
Erase highlighter only leaves fills. The standard eraser's bite is worked out
as the eraser moves, by the engine, against the ink as it is then, and
kept as standard areas along the stretch of line it took, so the stroke
draws the same wherever it opens and later ink changes nothing of it.
Each eraser keeps its own size in points
across on the glass, so it is the same size on the screen at every zoom,
and on the page it reaches that size divided by the zoom: zoomed in, it
takes less of the page, zoomed out, more. The circle drawn under the
Pencil, the sweep and the mask follow that one conversion, made at the
Pencil's touch with the zoom then, so one use is one size. A pen's width
is the other way, a size on the page, because a stroke is the page's and
an eraser is the hand's. The bar's three widths are three sizes, one set
for every eraser, which the person sets from the bar (*The bar's widths
are the person's*), and a size saved before this rule reads as the same
number of points on the glass. The
eraser's menu holds two options, the same for every mode, as the
palette keeps them: with *Erase highlighter only* on, every eraser
passes over the other pens' ink as if it were not there; with *Switch
back after erasing* on, a use that took or masked ink puts the tool held
before back in hand when it ends, and a pass over bare paper keeps the
eraser. Both come off. The reason for the bite is that an eraser which
took only its circle's footprint had to be scrubbed (decided 2026-12-18,
the second walkthrough), and for the size on the glass, the maintainer's
"Same size on screen" (decided 2026-12-19, the ink feedback).

**A highlight close to straight lands straight.** With the highlighter's
switch on, which is how it comes, a stroke at least 16 points long whose
path bows from the line between its ends by no more than a twentieth of
that line, or a point and a half on a short one, and runs no more than
12% longer than it, lands as that line. Holding the Pencil still at the
end of any highlighter stroke, for draw and hold's time, half a second as
it comes, straightens it there, and its end follows the Pencil until it
lifts; that hold reports the highlight as drawn too, so one undo puts it
back, as draw and hold does. Either way the stroke keeps
its first and last real samples and no others: the line between them is
the stroke the person drew, and the samples between were the wobble a
straight line leaves behind. A curve stays a curve, a stroke that doubles
back is a scrub, and a Pencil resting where it landed is a dot. The
thresholds are taste, tuned on the maintainer's own writing, and live
in `StraightLine` (decided 2026-12-18, the ink tools).

**Draw and hold makes the shape a stroke was meant to be.** With draw and
hold on, which is how it comes, holding the Pencil still at the end of a
fountain, ball or brush stroke, for the time the person chose, half a
second as it comes, turns the stroke into the shape the engine reads in
it: a line, an arc, a line that turns at sharp corners, an ellipse or a
circle, a triangle, a rectangle or another polygon. Every stroke at
least 12 points long snaps to something: one that is none of those is
split where it turns and each stretch made a line or an arc, the fewest
that keep to the ink, so a candy cane is a line into an arc and a
scribble the lines and arcs that follow it; only a dab stays as drawn.
Settings has a switch for each family of shapes, all on as they come:
lines; arcs and curves; rectangles and squares; ellipses and circles; and
triangles and polygons. One more switch, for even angles and sides, locks a
line within 3° of a multiple of 15° onto it, makes a rectangle whose sides
are within a tenth of each other a square, and an ellipse 0.85 round a
circle. A family off gives way to the
next shape that fits, ending at the lines and arcs, which belong to no
family, so a hold always snaps; with arcs off those are lines alone. An
open shape's end then follows the Pencil until it lifts, a line keeping
to its 15° and an arc to its bow; a closed one stays as it snapped. An
open shape meets the open shapes holds made before it: its start goes,
as it is read, onto the nearest of their ends within 22 points on the
glass, and its end onto one as the Pencil passes that near. At the lift
the shape and the same pen's shapes it met are one stroke, each meeting
one corner the pen draws whole, so lines drawn one after another are a
polyline with no tapers or caps at their corners; a stroke that comes
back to its own start that way closes, as a hexagon of six held lines
does (decided 2026-12-20, the maintainer's hexagon). Another pen's shape
is met but not joined. The
shape is the person's ink, drawn by the
same pen at the force the hand drew with: the engine writes the shape's
own points as the stroke's samples, a second apart, so the pen's
smoothing passes through them and its speed thins nothing, and a closed
shape runs on past its start as far as the pen's tapers reach, so its
seam is drawn at full width. The reading, the shapes and their thresholds
are the engine's (`crates/tubercore/src/shape.rs`), so another platform
reads the same shape from the same stroke, and they are taste, tuned by
eye. The stroke reported with the shape is the
stroke as the hand drew it up to the hold, under an identity of its own,
and the notebook records it and then the shape as two entries, so one
undo puts back what was drawn and a second takes it away (*The seam*,
`inkChanged`). The hold runs nothing per sample but the arithmetic of
where the Pencil rests; the engine reads the shape once, when the hold
is long enough, and moves an open one's end as the Pencil moves after
it. The reason is the maintainer's, who uses draw and hold a lot and
asked for it to be customizable: switched off, and its
wait set (decided 2026-12-18, the second walkthrough); that every line
snaps, and each shape has its own switch, is their ask after a held
candy cane did nothing (decided 2026-12-20, the ink feedback).

**Paint bucket fills what lines close.** A tap of the Pencil, or of a
finger, inside an area closed by ink fills the area with the tool's color,
under the lines. While it is in hand a finger's tap is only that, on a
picture and a link too, since a drawing over one is there to be filled, and
a double tap types nothing. A selection or an open text box is put down
first, as with a pen. A hand beside the Pencil fills nothing. The outline
runs along the middle of each line, so no paper shows beside the line at any
zoom and no color passes it. What closes an area is the page's ink as it is
seen: the fountain, ball and brush pens' lines, shapes made by a hold among
them, less what an eraser took, and the colors already there, which a new
one goes up to and not over. On a page in plies the lines are those of every ply
in sight, and the colors that a new one stops at, or that a tap changes, are
those of the one written on. A highlight is a wash over writing and closes
nothing. Neither does the page's edge, nor what is in a picture, a PDF, a
text box or the paper: a person sees those as what they draw on, and a tap
beside a drawing would otherwise paint the page.

A hand leaves gaps. One up to 12 points wide on the glass, so finer the
further in the page is zoomed, counts as closed, where a line ends and the
gap is narrow beside the area it opens; the color runs straight across it.
If that leaves the place open, two lines that come as near anywhere count
too, so circles that nearly touch close what is between them. An area inside
another keeps out of it, whether it is a circle's middle or a letter's, and
is filled by a tap of its own, but the paper between the letters of a word
is the area round the word. A tap on a line, or within a few points of an
area on paper that nothing closes, is the nearest area's.

Where nothing closes the place, nothing is filled, however the ink lies: the
page is never flooded and nor is a board. A small label beside the tap says
so and goes by itself (`foundNothingToFill`).

A tap on color changes that fill's color, unless lines drawn since part it,
when the part tapped is filled over it. The color it already has changes
nothing and leaves no entry. A tap is one entry in the history. The color
spreads from the tap in 0.3 seconds, or is there at once with Reduce Motion,
and nothing waits for it: the ink is the notebook's when the spreading
starts, and an undo or another stroke needn't wait for its end. A fill made
is ink like any other: it is lassoed, moved, resized, recolored, copied,
erased, exported and synced as a stroke is. It is not writing, so no reader
is shown it, and a scribble takes one only with the lines round it, as the
stroke eraser does.

The engine finds the area (`crates/tubercore/src/fill.rs`), once a tap, off
the main thread, from the shapes it already holds of the page's strokes; no
sample of the Pencil's costs more for it. It begins as the Pencil comes
down, and is thrown away if the touch turns out to be no tap. A tap is
answered for the ink the tap before it left, and lands when no other use is
open on the page: the next stroke needn't wait for it, and it waits for that
stroke to lift. The distances are taste, tuned on drawings by eye (decided
2026-12-22).

**Pen gestures act only on the ink under them.** A pen gesture is a
shape drawn with the fountain, ball or brush pen that does something
instead of staying as ink; the highlighter draws none. There are two, each
with its own switch, both on as they come. *Scribble to erase*: a stroke that lands shaped
like a scratch-out takes the strokes under it, and itself, in one entry,
so one undo puts back what it took. Its shape is read first and the page
only after: it runs back and forth along its long side, at least four
passes each crossing most of the way, with sharp turns at their ends and
its path folded many times into its box, at least 10 points across, and
the $Q point-cloud recogniser (Vatavu, Anthony and Wobbrock, 2018) finds
it nearer a scribble than a circle, a rectangle, a line or an equals
sign. Then a stroke goes only when at least half of it lies under the
scribble's outline, so a stroke the scribble grazes stays, and it is
writing only unless the scribble's option takes highlights and the
shapes draw and hold made too. A scribble over nothing is ink. *Circle
to select* takes what a loop goes round by either of two holds, which
Settings offers as While drawing, After drawing or Either, as it comes.
While drawing, a pen stroke held still for draw and hold's time, whether
draw and hold is on or not, is read before draw and hold reads a shape:
a closed loop the recogniser finds nearer a circle, round ink the lasso
would take, stops being a stroke, draws as the lasso's line, and selects
what it caught when the Pencil lifts. It adds
no ink and reports none. A loop round nothing is draw and hold's circle,
or a stroke as drawn with draw and hold off. After drawing, a pen
pressed near the line of a loop that has landed, a loop most of the way
round and round ink, and held there, turns the loop itself into the
lasso's line: round from where it was drawn from, its ink gives way to
the accent's dashes, at the stroke's weight or a bold line's, and when
they have gone round, the loop is the lasso: it selects what it goes
round, and the loop goes in one change, so one undo brings it back. A
held Pencil's drift does not end the press; lifting, or moving as a
stroke does, before then leaves the loop as it was, and a press that
lifts adds no dot. A selection either hold made goes at the next pen
touch or tap off it, which draws nothing, as the lasso's own does. A press anywhere else, on a word, an
arc or a loop round nothing, is ink as it always is. A loop reads as one
when it turns at least three quarters of the way round its middle and
its end comes back within a share of its size of its start, read once
round when it runs on. Both holds click on an Apple Pencil Pro as the
loop becomes the lasso, as draw and hold clicks when it snaps (*A hold
that does something under the nib clicks*). The thresholds live in
`StrokeGestures.swift` and `PointCloud.swift`, and they lean to ink,
because a gesture that takes a person's writing is the worst thing one
can do; a corpus of synthetic handwriting, loops, `e`, `o`, `0`, `8` and
cursive words, holds the false positives. These are the tip's gestures,
not the Pencil's own double tap and squeeze (*The Pencil's own gestures
are the editor's*), and Settings names the two apart. The reason is the
maintainer's: "Pen gestures needs to be implemented and able to be
enabled/disabled" (decided 2026-12-19).

**A hold that does something under the nib clicks.** When draw and hold
turns a stroke into its line or shape, and when circle to select makes a
loop the lasso, the canvas asks the system's canvas feedback for one
click at the nib, which plays on an Apple Pencil Pro and on nothing else,
and which the Pencil's own haptics switch in iPadOS Settings silences;
the app keeps no switch of its own. The canvas readies it as the Pencil
comes down with a hold in hand, so the click lands with the snap. A
scribble clicks nothing: it is read after the Pencil has lifted. The
reason is the maintainer's: "theres still no haptic feedback, especially for the
straight line snapping" (decided 2026-12-19).

**The ruler lies on the page, and a line begun at its edge runs along it.**
There is one, out or put away in each tab, and the bar's button, the menu
bar, its key and the ruler's own menu all ask the editor for the same
change. It is a tool for the hand and never a thing on the page: it is in no
save, no export, no undo and no report but the one that puts it away.

- *Which line.* A stroke of a pen or the highlighter is the ruler's when its
  first point lands on the ruler or within 18 screen points outside a long
  edge, and the nearer edge is the one it gets. That is decided once, from
  the first point, so no stroke waits to be judged and none changes its mind.
  Writing further off is writing.
- *What is kept.* Every point after it, the predicted ones too, is moved
  straight across to a line half the pen's width off the edge, so the ink
  touches the ruler and none of it is under it. The point keeps its time, its
  force and its tilt, so a pen presses and tapers as it does by hand. The
  line goes on past the ruler's end until the Pencil lifts, and on a board it
  stops at the board's edge. What lands is an ordinary stroke.
- *What it isn't.* No hold turns it, no press on a loop starts under it, the
  highlighter's straightening leaves it, and going over a line twice along
  the edge is no scribble. Erasers, the lasso, paint bucket and text pass
  under the ruler as if it weren't there.
- *What it costs.* The runtime asks where the ruler is as a pen comes down,
  and a stroke with no ruler near it carries nothing more. Moving a point
  onto the line is arithmetic in the canvas's recognizer, the one place that
  may run for each of them (*Structure*).

One finger or a pointer slides it and two fingers turn it, the ruler staying
under both. It stops at every 15 degrees, a little more firmly at the
quarters and the eighths, and clicks there on an Apple Pencil Pro. The Pencil
never moves it: a Pencil that comes down on the ruler draws at its edge. Nor
does the hand that writes: nothing moves the ruler while the Pencil is on the
page, the side of a hand never does, and a finger still resting on it when
the Pencil lifts has to travel further before it does.

It lies on the page, so a pan or a zoom carries it, by the middle of its
measured edge, and what it was lined up with stays lined up. It keeps its
size on the glass, and its marks are the page's own inches or centimeters, so
they open out as the page is zoomed. It is pushed along rather than lost when
its middle would leave the part of the window the chrome leaves clear, and
where a page is turned at a time the pages turn under it. A finger on it
moves no page.
(The maintainer, 2026-12-22, from the drawings: a ruler that "waits in the
toolbar's own edit mode".)

**The zoom window shows a part of the page enlarged.** There is one, out or
away in each tab, and the bar's button, the menu bar, its key and the
window's own Close all ask the editor for the same change. It stands along
the foot of the canvas. What it shows is a frame on the page, and what is
written in it is the page's: the same canvas, the same recognizer, the same
engine, one stroke, one report and one undo, at the pen's own size. Nothing
in a save, an export or a thumbnail knows of it.

- *Every tool works in it* as it does on the page, measured at the window's
  own size: what a tap covers, how near a loop must close, how still a held
  pen is. A selection made in it has its frame and its toolbar in it, and is
  put down when the window closes or leaves the page. The ruler lies over it
  as over the page. Only a text box opens on the page itself, where the
  keyboard leaves it in sight, and *Crop* and *Remove background*, asked of a
  photo in it, open over everything as they do from the page.
- *Writing on the page itself goes on working* while it is out. One use is
  open at a time, and the recognizer it began in has it to its end.
- *A page's lines are the paper's.* Ruled, squared and dotted paper has
  them, and the frame sits on one. Paper without, staves, boxes, a PDF, a
  photo, a page on its side and a board have none, and there the frame goes
  down by most of its own height.
- *It goes on by itself* when a pen's stroke has reached the shaded quarter at
  the end of the window, and only once the Pencil has been up for 0.4
  seconds; each landing starts that over, and a Pencil that hovers there
  holds it up to half a second more. So nothing moves under a pen that is
  down or between the strokes of a letter. It goes along by three quarters
  of its width, which keeps what was in the shade in sight. At the end of the
  line it goes to the next, as far in as this one began. A Pencil that lands
  within 0.15 seconds of its going was still writing, and finds it back where
  it was; one that lands later finds it arrived, before its first point is
  read. An eraser, the highlighter, a held shape and a stroke since undone
  never make it go. At the page's last line it stays: it turns no page and
  adds none. A tap on *Moves along as you write* turns all of this off.
- *The arrows* go the same ways when asked. The one down, at the last line,
  goes to the next page's first line, and past the notebook's last page adds
  one where a pull past it would.
- *Which way.* The first language handwriting is read in says which way a
  line runs. From right to left the shade is at the left, a line begins at the
  right, and on is left. For a left hand the bar is the other way round, so
  that the arrows are never under the hand that writes.
- *A finger* drags the frame, sizes it by its corner, and lets it down on the
  line it is nearly on. In the window one finger slides what it shows and two
  size it, a tap is the page's, and none of it answers while the Pencil is
  down or has just left. The bar's buttons take no palm.
- *Which page.* The current one, once the pages rest, unless the one it has
  is still in sight with its frame in a strip. Each page is come back to where
  it was left while the window is out. A page without a canvas is an empty
  sheet until it has one.
- *It opens* where the last visible stroke in view ends, on that line, or at
  the start of the first line in view. It is never open when a notebook
  opens, and there is none in a notebook open to read only.

It covers the page's foot and moves nothing there: no page is fitted anew. The
page may be scrolled clear of it, even at its fit, and is when the frame goes
under it. What else stands at the foot, a toolbar, the page's number, a
shape's card, a recording's capsule or a banner, stands over it, and a docked
pane, the pages sidebar and a toolbar at a side stand beside it. A keyboard
covers it. It is a floating panel, and one is up at a time: Find, a floating
Ask pane, the Writing card or the Elements panel puts it away, and it them.
What was selected in it is selected on the page then, for the card to be
about. The eyedropper reads the page and not the window, which fades while it
is out.
(The maintainer, 2026-12-22, from the drawings.)

**The lasso takes what it touches.** A freehand loop closes at the lift
and a rectangle keeps its dragged corners. The outline stays up, even
when the region is empty. Any overlap with the visible ink of a stroke
or the placement of an unlocked layer selects the whole item. In
Settings, Selection sensitivity extends that reach by a distance in
screen points, without changing the outline. A fill is taken by a loop
that crosses its edge or goes round it. One drawn wholly on its color is
about what is on the color, a word in a filled box, and takes the fill only
when it takes nothing else. What is out of sight is not taken: ink wholly
under a sticky note or a table is left where it is, and ink wholly under a strip that is
down goes only with the strip, when the loop goes round all of it. Duplicate is the one
action that lets the outline go: the copies are selected instead, in a
box that fits what they draw, since the outline is where the originals
were gathered and says nothing about the copies (decided 2026-12-22).

A lift that took something brings the floating toolbar up under the
region, in lightly tinted Liquid Glass with the app's own icons, and above the
region where there is no room under it. A tap on the region puts it away
or brings it back. Over a region that took nothing it comes only for a
tap, unless a photo, a PDF page or a locked layer is under it, which the
lasso leaves where it is and Ask can be about. It
leaves while the region is dragged and returns at the drop. Color shows
the color the strokes are in, its choices stay up while one after another
is tried on the page, and the selection stays through all of them. Resize
gives what is selected a plain frame that fits it, with a handle at each
corner and one to turn it by; a turn within three degrees of upright, or
of a quarter from it, comes to rest there. A dragged selection lines up
with the edges and middles of what else is on the page, and the page's
own middle, when it is within a few screen points of one, and a line
shows which. With Line up items off it goes only where it is dragged. The touch that closes a menu or a panel of the toolbar's
does nothing else. A mixed move, resize, recolor, duplicate or delete has
one history entry (the maintainer, 2026-12-22), and so has Front or Back, which puts what is
selected above or beneath everything else on the page, ink and layers
alike (*Layers and ink share one order*).

**Straightening moves a person's own strokes, a word at a time.** Writing is
in a lasso's toolbar only when the selection holds a pen's lines that go up
and down as letters do, and opens one card beside the selection, on the tab
it was last on. Its Straighten tab puts every line of handwriting level,
evenly down the page or on the paper's own rules, its words standing on it and
nearer one size. Writing that is all on one sticky note or one table is made
level with that, however it is turned, and each stroke stays on the note or in
the cell that holds it. No model reads the
writing and no stroke is drawn again: each word's strokes are turned, moved
and scaled the same both ways together, so its letters keep their shapes, and
the pen is made as much wider as the word is made smaller, so the line keeps
its width, and its pressure is in the samples, which stay.

Lines are found from where the ink is and the order it was written in: a run
of letters each beside the one before, until the pen goes back for the next
line, joined to the runs it goes on from. The order is what tells apart lines
that touch or cross. A line may be up to 24 degrees off level. Words are the
letters no wider apart than a letter; a dot, an accent and a cross go with the
letter they are nearest; and an underline, a crossing-out, a ring, a root and
a highlight with the words they touch. The gaps between words are kept. Each
paragraph is evened out by itself, so two columns stay two, lines that start
within a letter or two of each other start together, and one set in farther
stays in. A gap three fifths wider than the rest of its paragraph's is a line
left blank, and stays as many whole lines wide. A heading and a small note
keep their size. It works by shape alone, so any alphabet written along a line
is straightened, from either side.

What is no line of writing stays where it is: a stroke taller than four
letters, such as a drawing, a bracket or an arrow, and the few letters inside
a drawing, which are its labels. So does everything in the selection that is
no ink. Writing over a photo or a PDF is straightened over it, and what is
printed there is not looked at. Writing that runs up or down the page gives no
lines, and then the card says so and does nothing.

Three sliders say how far, and the page follows them as they move: what the
canvas has is the strokes' ink once, and each step sends only the words'
moves, so a page of a thousand strokes follows in the frame. While a finger is
on a slider the card stays under it, whatever the words do. When the words
have come to a stand under the card, it goes to where it covers none of them,
and stays where it is if there is no such place. Nothing is an edit until it
is kept. Done keeps it, as one history entry; so do a touch on the page, which
does nothing else, another tool, another button, another page and closing the
notebook. Close, and undo while the card is up, send the words back where they
were written and leave the history alone, and so does any change to the page's
ink from elsewhere. A step that would put a word off the page is not taken:
its line grows less. There is no Writing in a notebook open to read only,
where nothing is selected. (The maintainer, 2026-12-22, from the drawings.)

**Handwriting is typed only when the person asks, and from what they can
see.** The Text tab of the same card shows what the selection says, in the
languages the person reads in, on this iPad. It is read a line at a time, by
the lines Straighten finds, a paragraph after another and a column after
another: the reader of strokes is asked what each line's own strokes say, and
the reader of pictures, shown them level, one size and well apart, what those
lines say that the first can't read or runs together. So a line keeps its
strokes, whatever a reader would have taken for a line. One that neither can
read is an empty line among the words, and the card says how many there are.
The letters inside a drawing are its labels and stay with it. What was read
can be changed there before it is used, and is still as they changed it when
the same writing is chosen again. When nothing could be read, the card says
that and offers nothing to press. Copy text copies the words as they stand.
Replace writing puts them in a text box where the writing was: a line for each
of its lines, blank ones kept, its first line on the foot of the writing's
first or on the rule nearest it, its small letters as tall as the writing's,
each line in the color most of it was written in, and in the typeface last
typed with. A line that would run off the page makes the words smaller, to
three fifths, and after that it wraps. The box is text like any other. What
leaves the page is the writing on those lines, with its underlines and
crossings-out. A line that couldn't be read stays as it was written, in a gap
the words leave it, and goes too once its words have been typed in; a drawing,
an arrow across lines, a highlight and a fill stay. The two are one history
entry, and the box is left selected. Writing that is all on one sticky note is
read as the note is turned, and its words are typed on the note, under any
there already: a text box over it would stay behind when the note is moved.
Writing that is all in one cell is typed in the cell the same way. Nothing is
typed on a whiteboard yet, a locked note or table takes no words, and
words from several cells have no one place to go, so
there they can be copied and no more (the maintainer, 2026-12-22, from the
drawings).

**A formula is read by the iPad's own model, and goes on the page as ink.**
The Math tab of the same card is there only where the system has a model that
can look at a picture: iPadOS 27, with Apple Intelligence on. It is handed a
picture of the selection's ink, black on white, and asked for its LaTeX, when
the tab is opened and not before; nothing leaves the iPad and nothing is
downloaded. The strokes' own reading is not handed to it, since that made it
worse, and the assistant is not asked. What comes back is text from a model:
it is read by `MathMarkup`, which knows the LaTeX notes are written in and
says what it can't read, and is never run or shown as anything else. The card
shows it set in type over its LaTeX, which can be put right there, and what is
set follows as it is typed.

Copy LaTeX copies it as it stands. Replace writing sets it in STIX Two Math,
which every iPad has, and puts its outline on the page as one fill in the
writing's place: as tall as the writing, or up to a quarter wider, in the
color most of it was written in, at its place in the page's order, on the
sticky note or in the cell that held it. Every pen line in the selection goes, since a long
bar or a root looks like a drawing to anything that looks for words. The two
are one history entry, and the formula is left selected. It is a fill (*Paint
bucket fills what lines close*) and no picture or PDF: a fill follows a dark
page, takes a color, is on a whiteboard, is cut by the erasers, goes to
GoodNotes and a backup, and is sharp at any zoom and in print, with nothing
new in the format. What a fill does not have is its LaTeX, so a formula on the
page can't be opened and changed again: the card is where it is changed, and
undo brings the writing back (the maintainer, 2026-12-22, from the drawings).

**Clearing a page leaves what is locked.** Clear page deletes the ink and
every layer that is not locked, and keeps the paper. On a page in plies that
is the one written on, and the sheet says which. Delete items deletes
the kinds chosen: pen strokes, highlights, fills, text, images and PDF clippings,
links, tape, sticky notes with what is on them, tables with what is in them,
shapes, arrows, on a board the paper of the pages lying there, or the
assistant's notes. Ink on a note or in a table is that's here, and goes with
it alone. A lock refuses a delete here as it does
everywhere. Each has one history entry (the maintainer, 2026-12-22).

Swiping past the last page adds one after it, and past the first adds
one before it (decided 2026-12-22), while Pull to add
page is on. With it off the pull springs back, shows nothing and reports
nothing. The runtime reports the boundary with a sequence number and
rubber-bands until a
`setPages` answering that number arrives in the same pass. If the
notebook refuses to add a page, no answer comes and the runtime springs
back. A new page exists on disk only once the index has been written.
While the pull is under way the runtime shows how far it has to go, in
the ground the pull uncovers: a ring that fills with the pull, an arrow
and `Pull to add page`, and once the pull is far enough that letting go
would add a page, the ring full and `Release to add page`. It is drawn
from the scroll position on each frame, by the runtime, and reports
nothing (decided 2026-12-18).

**A board is panned and zoomed freely, one at a time.** One board is on the
screen, whatever the page scrolling is set to, and no swipe and no pull
leaves it: another board is opened by asking for it. It zooms from 10% to
the pages' deepest zoom, 100% being a point of the board to a point of the
screen, and the Pencil writes at every zoom. It is never fitted or centred,
and it opens at its camera. A finger or a pointer moves the camera, and the
Pencil never does. Ink, and whatever is dragged, stops at the board's edge
(decided 2026-12-18).

The zoom's percentage and Fit are the canvas's own, drawn by it in the
corner the chrome leaves, because the percentage changes on every step of a
pinch and no view of the editor's is told a zoom. Fit shows all the ink, no
larger than it was written.

**Boards are kept in the sidebar the pages are,** in an order of their own,
each by its name or, unnamed, by its number. Deleting one is asked about
first and is one undo step, which holds the board as it was, its name with it:
a whiteboard has no trash, so with the step the board is gone for good, when
the whiteboard is closed at the latest (the sweep of 2026-12-23). One that
can't be read goes at once. The last board stays.

**A board's ground is drawn by the canvas,** every frame, from the spacing
a drawn paper has, or the ground's own, in the appearance's own mark color.
Picking another ground keeps the spacing and the point it is counted from, and
so does a board added after one. No picture of a
board's whole extent is ever made, and a cover or an export draws the part
it shows. Zoomed out, marks closer than eight
points on the glass are drawn every second, fourth or eighth, so the ground
never turns to gray.

**A board's layers are a picture each,** laid over the ground where they
lie, because two of them can be too far apart to share one. A picture is
made once, at the photo's own pixels or half again what 100% shows,
whichever is less, and no larger than a page's composite, and is made again
only when its layer changes. A drag moves the pictures themselves. A photo
or a link is put in the middle of the screen, at a size that suits the zoom
it is put there at. A layer's middle stays on the board. A board holds
everything a page does. What is typed is typed on a page and brought, or put
there by the assistant: until the text editor
does boards nothing is typed there, on a sticky note, a shape or a table either, and
the words that are there are moved, sized, colored, copied and found as on a
page.

**A page on a board is a sheet of its paper.** It is a layer of its own kind:
the page's size as its paper lies upright, and the paper, always a drawn one.
A photo or a PDF page that was the paper is printed on a blank sheet, as a
template's artwork is, in its own colors. What was on the page is not in it:
that lies over the sheet as things of the board's own, each of them ink, words
or a photo still. The sheet casts a small shadow and has a thin line round it.
On a dark board it is dark paper, whichever its own color, since the ink on it
is the board's and is drawn light there; and what is printed on it is turned
over, as a dark page's is.

A page is moved as one thing. A tap with the lasso on its bare paper takes the
sheet up with everything on it: each stroke and each unlocked thing over it
whose middle is on it, but for what is on another page lying over it there.
From then on it is a selection like any other, and what can be done with a
selection can be done with a page. A tap on something on it takes that alone.
A loop drawn on a page is about what is written there, so it takes the sheet
only when it goes all round it. With a pen in hand a page is what is written
on, and a tap or a press on it does nothing. Locking one locks the paper where
it lies, and what is on it can still be taken.

Paper covers. A page let go over anything it was not over before comes to the
front with what is on it, in the same step, or the writing beneath would run
across it. One copied or pasted there does the same.

Pages of one paper and size share one picture. A board's pages are drawn with
40 million pixels between them, three to a point where there are few and fewer
where there are many, so a PDF's fifty pages cost what a few photos do; where
the screen shows more than that, the part of each page in sight is drawn again
at the screen's own once the zoom comes to rest, as a page's is.

**A notebook becomes a whiteboard as a copy.** Make whiteboard, in the
notebook's ⋯ and its menu on Home, asks one thing, whether its pages go in a
row, a grid or a column, and says how many boards they take. The whiteboard is
made beside the notebook, in its folder, under its name and the word
whiteboard, and opens when it is ready. The notebook is only read, and
nothing ties the two together after.

Every page is there in order, 96 points from the next, with all that was on it
where it was: ink, typed words, photos, clippings, links, tape, sticky notes
and tables with what is on them, shapes, and arrows still on their shapes. A link to
another of the notebook's pages goes to that page still, in the notebook. What
was locked comes unlocked, or it would stay behind when its page was moved. A
page's own order is kept, and the times things were put on it are not: each
page's first raised thing is raised at one time with every other's, so that
fifty pages part the board's ink no more often than one does. The assistant's
notes, My notes, the bookmarks, the side tabs, the pages in the trash and the recordings
stay with the notebook, and the dialog says so of recordings when there are any.
A link printed in a PDF opens nothing on a board.

At most 50 pages go on one board, and no more than fit between its edges, so a
long notebook makes several, each named for its pages. It is made as an import
is, a page at a time, and named in the library last: stopped halfway, or
refused by a page that does not read, it leaves nothing (decided 2026-12-23,
with the drawing the maintainer approved).

## Rendering

A composite is the paper and every static layer except a text layer
being edited, which the runtime draws live over the composite until the
edit is committed. The layers raised above any of the ink are not in its
picture: those raised at one time are a picture of their own beside it,
on nothing, over the part of the page they reach. It is rendered by the `Renderer` actor at no more than
`maximumLongEdgePixels` (2800) on the long side, and sent to the canvas as
an immutable `CGImage`. A composite result that a later render has
superseded is dropped. Paper and
layers are never drawn per frame: the composite is drawn once into a
texture, and each frame lays it down at the page's zoom and offset. The
canvas draws the paper, the composite and the ink in one Metal frame, so
a pan or a zoom moves them together, off the main thread, driven by a
`CAMetalDisplayLink` of its own. All pages are drawn on one render thread,
zoom windows on another and audiences on a third: links late on threads of
their own at the same moment overrun a list QuartzCore keeps of them, and
the app is quit. Only the page being read and the zoom window ask for frames
while nothing changes. The kept ink is drawn into two layers, the
highlights and the other pens, only when the ink or the viewport
changes; a frame of writing draws those two and the stroke under the
Pencil. A page with fills has a third for them, beneath both, which one
with none never makes. Where a page has raised layers, those hold the ink above the
last of them, and all that is beneath it, the ink between them too, is
drawn into one more, again only when it or the viewport changes, so a
frame of writing costs the same; a page with none has no such layer. A page in
plies has those beneath the one written on in the composite, their ink too,
and those above it as one picture on nothing, laid over the stroke under the
Pencil with, where the one written on is seen through, the page's picture at
the part of it that shows: again one layer, drawn when a picture or the
viewport changes. Writing on another ply begins at the choice and not at its
picture: until that lands the canvas draws the ink of the ply left as well, so
nothing on the page blinks and no stroke goes where it was not meant. The kept
ink waits on the GPU in runs of strokes whose bounds
belong to the strokes, so an erase builds again the run it touched and
not the page. The zoom window is a second view of the same renderer: the
runs, the pictures and the stroke under the Pencil are the page's, and only
the viewport and the layers drawn for it are its own, from the first time it
opens until it is put away. A stroke is drawn first in the view it is
written in; the other gives way for up to 2 ms of the same frame, and waits
for the next if it must. Highlights are drawn together at the highlighter's opacity,
beneath the other pens, so they do not darken where they cross and never
dim the writing they mark; a raised layer covers the highlights older than
it, and those since are laid on it as on the paper. The text box and the selection frames are
UIKit views in the page's zoomed content, above the ink. The renderer's asset cache (48 MB) and thumbnail cache
(32 MB), the library's covers (24 MB), and the notebook's page cache (a share of the memory left, *The notebook keeps the
pages shown last, within a budget*), each declare their owner, their
limit, and what evicts from them, at the point they are declared. A cache that cannot state all three is
forbidden. A board's pictures have a limit between them too, 40 megapixels
for its pages and as many for all else on it: past it, each is drawn with
fewer pixels a point, and where the canvas is zoomed in past them what is in
view is drawn again at its own sharpness, as a detail is. A value larger than a cache's bound is not cached and evicts
nothing for it: under the 256 MB asset limit a PDF larger than the cache
is an ordinary case, and an insert that first emptied the cache would
have every other asset on the page decoded again for every render
(thermo-canvas-04, arch-canvas-03). A thumbnail is 480 pixels on the long
side and is rendered by the `Renderer` actor from the notebook's ink, or
from the page's files when the page is not loaded, in the page
appearance the notebook was last told, which its key carries; rendering
one loads nothing into the notebook, marks nothing dirty, and is
cancelled when nothing wants it.

**Typed text is as sharp as the ink at every zoom.** The composite is
about two pixels a page point, and the screen draws the zoom times its own
scale, so on most iPads, at the fit and past it, the composite alone is
magnified and goes soft (the maintainer's report of 2026-12-19). When a zoom or a pan comes to rest past the composite's pixels
by more than a tenth, the canvas reports the part in view (`viewSettled`),
an eighth of it again past each side, and the notebook renders that part
through the same draw path at the screen's pixels, capped at
`maximumDetailLongEdgePixels` (4096) on the long side, at most 64 MB. The
canvas draws it over the composite in the same Metal pass, where it
reaches. The raised layers in the view come with it as pictures at the
same scale. The detail is never kept: the notebook holds the composite alone,
and the canvas holds the detail only as a texture. Every composite of the
page comes with a fresh detail of the view while the view stands, so a
commit's picture never lands soft. During a pinch nothing renders: the
detail is magnified with the rest, and sharpens on the frame after the
next one lands. Zoomed back to where the composite is enough, the canvas
lets the detail go and says so; retired, the notebook forgets the view. Thumbnails, exports and flattened pages do
not use it. The zoom window has a detail of its own, its close-up, of the
part it shows and what it would show next, so that a move along the line is
sharp as it lands. Each of the two is kept until another comes or the base
picture changes, and a close-up of a picture the canvas has is made into its
texture off the main thread, because it comes while someone writes.

**A stroke is kept once and drawn two ways.** A page is drawn in one of
two appearances, light or dark, and nothing a notebook holds changes
with it. Every colour on a page is kept as its day colour, and a dark
page draws each as its night twin. The ground is white on a light page
and `#1C1E22`, the night paper, on a dark one, in every theme, so a page
draws the same wherever it is opened. Yellow, green and blue paper are a
pale tint on a light page and the night paper with that hue in it on a
dark one, each as light or as dark as the white or the night paper to
within what a twin's contrast can spare, so the same ink reads on all of
them. A page on `dark` paper is a dark page in either appearance: the
night paper, and everything on it drawn as its night twin, so writing
kept black reads on it and still reads when the paper is changed back.
Paper of any other color is that color in either appearance, since a person
picked it by eye, and how dark it is says how the page is drawn: dark when
white reads better on it than black does, and light when it does not, so
black ink reads on every paper there is. A color chosen for a page's lines
or margins is kept and drawn as ink's is. The twin is one pure function, `night_twin` in
`crates/tubercore/src/appearance.rs`, reached through `InkEngine.swift` and
nowhere else, and it is its own inverse to within the rounding to whole
bytes. Black and white trade places; every other colour keeps its hue
and its share of the chroma its lightness allows, and its lightness
moves so that its contrast against the night paper is its contrast
against white, along a curve whose one fixed point is the grey that
reads alike on both papers. It lives in the engine because the engine is
what every platform links, so a notebook opened elsewhere is drawn in
the same colours. On a dark page the twin draws every pen's ink, typed
text, the paper's marks and a link's frame. The highlighter's colour is
drawn as kept: a highlight is a wash laid under writing at the
highlighter's opacity, and its twin, being dark, would not be there on
dark paper. An image and a PDF page, as paper or as a layer and not as a template's
artwork, are drawn as they are and never inverted or recoloured, and a page whose paper is one
is drawn light in either appearance, its ink and text as kept, because
what is written on a worksheet is read against the worksheet; each page
in `setPages` says what its ground is, a picture's or a drawn paper's
color, and the runtime is told that and not the paper. An export, a
flatten and the picture a question sends draw a light page whatever
appearance the page shows, because the page leaves the app, a flattened
page becomes an image that a dark page would then draw as it is, and a
colour the model names is then the colour the notebook keeps. The paper's
own color is the page's, so an export keeps it, `dark` among them: the
person chose it for the page, not for the room. A flatten and a question's
picture draw paper that makes a page dark as white, for the last two of those
reasons. The canvas, the renderer, a thumbnail and
a cover each ask the one function, so a stroke under the Pencil is drawn
in the colour it lands in and reopens in. A colour picked on a dark page
is kept as its twin, so it reads on white too, and the toolbar's colors,
the color menu and the text style's colors show each color as the
page in hand draws it. With the highlighter in hand they show it as it lies on
white paper, on either page. A change of appearance encodes nothing and writes
nothing: the runtime is told it, the notebook renders its composites
again, and every thumbnail is keyed by it. Which appearance a page has
is resolved in one pure function, `PageAppearance.resolve`: the
notebook's own, when it has one; otherwise the pages' setting, always
light, always dark, or matching the app, which is dark when the theme in
hand is a dark one. A cover in the library is the first page as it would
open now, by that same function, because the library shows what the
person will see. The reason is the maintainer's: a person who chose dark
wants the page dark too, a person who works in a palette after dark must
find the same colours when the app turns light and back, and anyone may
keep a notebook, or every notebook, light (decided 2026-12-18, the dark
pages, from the mocks `Dark-Follow`, `Dark-OptOut` and `Dark-Pairs`).

**An asset is read and decoded once, at render size, for every render
waiting on it.** A read in flight is recorded until it lands, and a render
that misses the cache while one is in flight waits on that read instead of
opening its own. The record is not a cache and declares no bound, because
nothing stays in it once the read lands. The `Renderer` actor is reentrant
across that read, so without the record the five window pages that open
on a lecture PDF read it five times, each a whole copy (thermo-canvas-04).
An image is decoded at no more than `maximumLongEdgePixels` on its long
side, the most any render draws, so a 24 MP photo costs about 31 MB and
stays cached instead of being decoded again on every layer change; an
image's aspect comes from the file's own pixel size, never from a decode
that may have rounded (arch-canvas-03).

`Paper` is a value in `TNModel` and drawing code in `TNRender`, and appears
nowhere else. Asset paper is decoded through the same cache as image and
PDF layers, and so is a page being flattened or exported.

**A board is exported as a PDF, a page to a board,** each page what is on
its board and half an inch round it, or, with nothing on it, what its cover
shows; a selection is one page round the selection. It goes out as lines,
so it is sharp at any zoom, or as one picture a page at 150 or 300 dots an
inch, for a reader that is slow on a long drawing. A page is no longer than
14,400 points, the most a PDF reader has to open, and a picture no longer
than 8,192 pixels; the sheet says the dots an inch it comes to. All of a
whiteboard goes out as a `.spud` too, as a notebook does. A board has
no PNG and no zip (decided 2026-12-18).

An export but a `.spud` is pages drawn by the `Renderer`, by the code that draws a
composite, into one PDF, or each into a PNG of its own; several PNGs go out
as so many files or as one zip. The person says which pages, what the file
is called, and whether the page's paper and what was put on it, its layers
and its ink, are in it; an export with neither is not made. Paper left out
is nothing at all: a PNG is transparent there and not white. In a PDF the
links on a page still open: linked words, a link to a page that is in the
file too, and the links of a PDF page printed with them. One to a page that
was left out is a picture of a link. Paper, text,
and an imported PDF page are vector; ink and image assets are pixels, the
ink drawn at asset resolution and an image as it was decoded, at no more
than `maximumLongEdgePixels` on its long side, so an exported or
flattened photo is at most 2800 pixels there and a layer stretched past
the page is drawn from that decode (arch-canvas-03). A ready page is drawn
from custody, unsaved ink included; an unloaded or loading page from its
files, decoded and discarded, installing nothing. A page the notebook
refused, or one whose paper or layer names an asset that does not draw,
refuses the export or the flatten rather than leaving a hole in it
(*Refuse at the narrowest scope*: nothing is dropped). The reason is the
homework: a page refused for its missing worksheet has page files that
decode, and drawn from them it is the answers on blank paper, which
handed in is worse than no export. A composite or a thumbnail for the
screen still draws what it can, because a page that stays in the app is
better seen with a gap than not seen, and a page leaving the app must be
whole (contract-14). Exporting marks nothing dirty, records nothing, and
is cancelled between pages; a walk the person cancelled leaves no file
and no refusal, even when the cancel cut a page's read short
(deepen-editor-03). What is exported is built in memory and handed to the
system's share sheet or its print panel; no file is written, a zip
included, so nothing on disk outlives the share. The library on its way to
GoodNotes, and the PDFs shared from Home, are too big for that (*The library
goes out as GoodNotes backs its own up*).

## Library

**One `Notebook` per notebook, and the ledger says which.** `Library`
keeps one ledger from path to checkout, and a checkout is one of two
things: opening, which holds the task that is opening it, or open, which
holds the `Notebook`. A checkout claims its entry on the main actor in
the same turn that finds its path free of a mutation in flight (*A
checkout waits for a mutation in flight*), with no await between, so the
path is held from then on. A second checkout of an open path gets
`.alreadyOpen` with the notebook's identity, and one of a path still
opening waits on that open's own task and reports what it reported:
`.alreadyOpen` when it opened, and the same fault when it failed. Nothing
polls for the first open, and no failed open is reported as anything but
its fault: the second tap of a double tap once polled every 10 ms, kept
polling after its caller was cancelled, and when the first open failed
reported the notebook as not found, so the banner named the wrong reason.
The open runs inside the opening entry's task, in this order: the
collision refusal (*A `NotebookID` is minted once and never rewritten*),
then `Notebook.open` on the notebook's store, found by its path.
Trashing a notebook
that is open or opening, or any folder above it, is refused with
the notebook's name. Move to Trash in Home does not stop there: it closes
each tab of a notebook it takes, the notebook itself or one inside a
folder it takes, through the editor's own close, and asks the library to
trash only what is left with no tab open. A tab whose pages would not
save stays open with its banner, and its notebook stays out of the trash
(the maintainer, 2026-12-19: "you should still be able to move to
trash").

**An open notebook can be renamed and moved.** So can any folder above it.
Its pages are kept by its identity and not by its path, so it stays open and
nothing of it is saved again: the ledger's entry takes the new path in the
turn the store answers, and `Library` tells `Workspace`, whose tab takes the
new path and name in that same turn (`onMove`). One moved by another iPad
goes the same way. A notebook still opening is let finish first, because
the open is looking for it at the path it is about to leave. The open
notebook's own menu moves it too, without going Home (the maintainer,
2026-12-23: "u should not have to close notebooks in order to mvoe it around
like inside another folder").

**An open notebook is duplicated as it is now.** It is saved first, words
still being typed among it, and stays open. One that can't be saved is not
duplicated, and the refusal says so: a copy of what was last saved would be
missing what is on the screen.

**A checkout waits for a mutation in flight.** A rename, a move, a trash
and a duplicate each hold their path in a set beside the ledger, from
before their first await until the store returns, and a checkout of that
path, or of one under a folder the set names, waits until the set no
longer holds it before it claims its entry. Then it opens whatever is at
the path: a notebook the mutation moved or trashed is no longer there,
and the checkout is refused as not found. Each side checks
and claims in one turn on the main actor, with no await between the check
and the claim, so neither slips past the other across the store's await:
a trash that finds the path checked out is refused, a duplicate saves what
is open and copies it, a rename or a move takes what is open along, and a
checkout that finds the path in flight waits. The reason is a checkout that won the
race. The mutation checked the ledger and awaited the store, and in
that await a tap opened the notebook; the mutation then moved it out from
under the open tab, so the tab and the tree disagreed about where it was,
and the only way out was discard
(decided M3 S1, F1, F2; thermo-data-12, durability-05, contract-12,
docs-07; critique C4).

**The library is objects in the space's root scope.** A folder is a
`folder` object whose identity is its `FolderID`, with its name, its
record (`formatVersion`, `folderID`, `color`, `symbol`) and when it was
made; a notebook in the tree is an `entry` object with its name and the
`NotebookID` it names, whose pages live in that notebook's own scope.
Each sits under its folder or the root. An item's path is the names of
the folders above it and its own, a notebook's with `.tubernotes`, worked
out at each request and never stored, so a rename or a move sets one
field. A star is a field on the item, so a star follows a rename, a move
and a trash, and comes back with a recovery. Every request is one turn of
the space's actor, so the check a mutation makes and the patch it commits
cannot be split by another request.

**Home shows one reading.** `LibraryBrowser` reads the whole library in one
turn of the space's actor, the tree, the stars and the trash together, and
holds it until the next reading. What is in a folder is worked out of it, so
a folder opens on what is in it, with nothing read and nothing to wait for,
and a place never shows what is in another. Going somewhere asks for a reading
too, for what changed meanwhile. The one that began last counts, whichever
comes in last; one that finds the library as it was changes nothing on the
screen; and one that fails leaves nothing standing. Choosing the place one is
at already changes nothing. A folder the last reading does not have is on its
way until one that began since has looked for it, and is then refused.

**A cover is kept.** It is a picture of a notebook's first page, or of a
whiteboard where it was last looked at, and can always be made again, so it is
never in the library, a backup or a sync. `CoverStore` keeps the last one drawn
in each appearance among the app's caches on this iPad, a file to a cover, by
the notebook, its last save and the build's way of drawing, so Home opens on
its covers after a launch: the first reading waits for those at the top of it,
a tenth of a second at most. It keeps at most 64 MB and lets go of the notebooks
changed longest ago; `Covers` holds at most 24 MB of them decoded, those asked
for last, and a cell off the screen holds none. A kept cover is shown at once
and is right only when it is of the last save; a whiteboard's is then compared
with where the board was left. What has to be drawn is drawn in the order it
was asked for, two at a time, and one nobody waits for any more is not drawn.
While Home is up and nothing is going on, the ones that are not kept yet are
drawn one at a time, the notebook changed last first, and not held in memory.
Each reading of the library says whose covers may be kept, and the rest go:
those that were deleted, and those that are locked (*What is in a locked
notebook is seen in it and nowhere else*), which go in the turn the lock goes
on. A font that comes or goes has every cover drawn again.

**Trash deletes nothing.** Trashing an item sets its `trashed` field to
a record, `formatVersion`, the path of the folder it sat in, its name and
when it was trashed, and nothing else; the item stays where it was, out
of every listing but the trash's, and what is inside a trashed folder
goes with it. An item trashed on its own and then its folder are two
entries. Recovery clears the field, back into the folder the item sat in
if that folder is still in the library, wherever it has moved since, and
at the root if not; under its own name, or the first free suffix after it
(*A taken name becomes `Name (n)`*). Deleting for good drops every
notebook in the entry from the space (*Only deleting a notebook for good
removes what it holds*) and kills the item; an item trashed on its own
inside it moves to the root and stays in the trash. Duplicate gives the
copy new identities, the notebook and every page, layer and stroke, so
the two share no object; a link inside the notebook names the copy's
page, a layer that does not read is copied as it is held, so the copy
refuses that page as the original does, and the assets are copied.

**Home says where a thing went, and can take it back.** A move and a trash say
where what they took is now, with an Undo that puts each back in the folder it
was in, for a few seconds and until the library is changed again or a notebook
is opened. It is not in the notebook's history (*Undo*), and nothing of it is
kept: over an open notebook Undo is the page's, so nothing is said there. What
comes back from the trash says where it went too. A drop on the folder a thing
is in already, or of a folder on itself or on anything in it, is no move and
is not offered as one.

**An unreadable record refuses only the item it describes, and says so.**
A folder record or a trash record that does not read, at another version,
missing a key, carrying one this build does not write, or naming a
color this build does not ship, lists its item with the fault
in its place: a folder without its record has no identity, so no star and
no decoration, and still lists what it holds; a trash entry without its
record recovers where its item is. A decoration on a folder whose record
does not read is refused with that fault and writes nothing.

**A folder's symbol is a name, and a name this build does not draw is
kept.** The list of symbols grows with no change to the format, so another
iPad may have given a folder one this build has never heard of. The folder
is drawn as a folder and is otherwise whole: its identity, its star, its
color and everything it holds. The name is not rewritten, and a new color
alone goes in beside it. A name that has been shipped is never taken back
and never comes to mean another drawing. Builds from before this rule
refuse the record of a folder with a symbol they do not know, as above:
they show the fault, write nothing, and lose nothing.

**A taken name becomes `Name (n)` for what the library makes; a rename
and a move refuse one.** A notebook or folder created under a name its
folder already holds lands under the first free of `Name (1)`, `Name (2)`
and so on; a recovery whose original name is taken lands the same way,
and so does a duplicate, whose name is `Name copy`. One function,
`freeName`, spells the suffix for all three. A rename or a move onto a
taken name is refused with `.alreadyExists` and nothing moves: a
second "New notebook" is the ordinary case, not a mistake, and a rename
onto a name in use is a mistake the user should see. The free name is
found and claimed in one turn of the space's actor, so two creates in
flight at once land under two names. A notebook is made before its entry,
in its own patch: a process dying between the two leaves a notebook no
entry names, which nothing lists and nothing loses. A name a person types
is trimmed at its ends and each slash in it becomes a dash, as in the name
of an exported file, because a path is names joined by slashes: "Calc 9/12"
is an ordinary name to ask for, and refusing it lost what was typed. That is
done where Home takes the name in, and the store still refuses one with a
slash in it. A create takes `New notebook` or `New folder` when
that leaves nothing: a name left blank is not a refusal, and this is the
one place a blank name is replaced (*Invalid states fail loud*). A rename to
nothing is not offered. A
recovery and a duplicate ask for no name, so neither trims one: the one
takes back the name the item was trashed under, the other the `Name copy`
above, each as it stands (decided M3 S3, M3 S4; round-two call: one
naming function; critique C5; simple-data-12, thermo-data-10).

**A `NotebookID` is minted once and never rewritten; a collision is
refused.** The library mints a notebook's identity when it makes the
notebook, by a create, a duplicate or an import, and from then on the
identity stands: nothing rewrites one. Nothing shares a notebook yet, so
every identity in the tree was minted here, and two
entries naming one notebook, which only a merge of two devices'
libraries could leave, are a fault in the library, not an arrival. The
identity index maps `NotebookID` to path. It is built off the main
thread and marks notebooks in the trash. It takes the entries in path
order, and the first found under an identity holds it; each later entry
under that identity is a collision, recorded by its path and left out of
the map, so an identity resolves to one path or to none. A collided entry
stays listed, and the library acts on it by path as on any item, but it
does not open: `Library.checkout` refuses a path the index recorded as a
collision, and refuses a path whose identity another checkout holds; a
link to a collided identity is refused with a banner that says so. The
refusal writes nothing. A link followed before the index is built is
refused with "still loading". An import mints new identities at the
boundary, as a duplicate does: what comes in never keeps the identity it
arrived with, so one file imported twice is two notebooks. The reason is the tabs: they are keyed by
`NotebookID`, so two open entries under one identity would release each
other's tab and leave one checkout held with no tab to save it on
backgrounding; refusing the second at checkout is what keeps that key
one-to-one (decided F2; durability-06, arch-data-05, contract-12).

**A saved template is a value to copy.** It is an object of kind `template`
under the space root, with a `name` and a `template` record: its identity,
its `paper`, always a drawn one, and, when it carries artwork, the `width`
and `height` of the page that was drawn for. It belongs to the library and
not to an iPad's preferences, so it syncs and is backed up with it. A person
makes one from the template editor, from a page, or from a PDF page or a
picture, and can rename, duplicate, edit and delete it. Two may share a name.
Using one copies its paper into the page. Nothing in a page says which
template it came from, so editing or deleting a template changes no page. One
whose record does not read is listed nowhere and costs nothing else.

A page saved as a template keeps its drawn paper, and its layers and its ink
become the artwork, as one PDF page, by day and without the assistant's
notes. A photo or a PDF page the page had for paper goes into the artwork
too, over blank paper, and so does artwork it already had (the maintainer,
2026-12-22: "I want users to be able to create their own templates too").

**An element is a copy to put down again.** It is an object of kind `element`
under the space root: something a person lassoed and saved, to put on any page
of any notebook. It holds whatever a selection can: ink, typed text, photos
and PDF clippings, links, shapes, arrows, tape, sticky notes with what is
written on them, and tables with what is in them. The assistant's notes are not in it. It holds copies, and
says nothing of where it came from but in a link, which says which notebook
its page is in. What it was made from can change or be deleted, and it does
not; it can be renamed or deleted, and no page changes.

It is the person's own work, so it is the library's and not an iPad's: it
syncs and is backed up with the library, its photos beside the saved
templates' artwork. Deleting one takes its photos unless another element or a
template has them. One is at most 2 MB besides its photos, since all of them
are read with the library's list, and a larger selection is refused as it is
saved. One whose record, layers or ink do not read is listed nowhere, stays
where it is, and costs nothing else.

They are in the order the person put them in, a new one first. Saving one asks
its name and nothing else, offers the first words typed in it, and two may
share a name. A library starts with none, and the app adds none of its own.

**Putting one on a page is one step.** Tapped in the panel, it goes where the
page is clear, nearest the middle of what is on the screen; dragged, where it
is let go. It is above everything there and it is what is selected. Each is a
new copy with new identities, its photos written into the notebook first. It
is as large as it was saved, made smaller to fit a page it is too big for, and
on a whiteboard as large on the screen as on a page, whatever the zoom; one
saved from a board is the size it was on the screen then. Its typed words come
with it, on a board too (decided 2026-12-23, with the drawing the maintainer
approved).

### Flashcards

A flashcard is a question and its answer, made of what a person wrote, and
asked again when it is about to be forgotten.

**A flashcard is a copy that remembers its page.** Made from a selection or
from a strip of tape, it holds its own ink, words, photos and tape, as an
element does, and beside them which page or board they came from. What is done
to the page after changes no card: a page is worked on, and a card is learned
as it was. When that page is gone the card is asked as before and only loses
the way to it. A card is changed by itself, in the sheet that makes one: which
line is the question's and which the answer's, and words typed under either.
The two sides are what was selected, split at the first line; of one line, at
its widest gap; and with tape in it, by what the tape hides. A strip of tape
alone takes the line it is on, or with nothing else there the line above. Tape
over a page's own print, which no selection takes, takes a picture of that part
of the page.

**A deck is a notebook's cards.** There is no other, so there is nothing to
file. The cards are in their notebook's or whiteboard's own scope, under one
object whose identity is worked out from the notebook's, so two iPads that each
make its first card make one deck. They sync, are backed up, go to the trash
and are deleted for good with it, and its photos are theirs. A copy of a
notebook, a `.spud` file and a GoodNotes file have none: they are the pages,
and how well one person knows them is not another's. A card is at most 2 MB
besides its photos. One that does not read is passed over and stays where it
is. Making a card, and answering one, changes nothing on a page: it can be done
in a notebook open to read only, and neither the notebook's date nor its cover
moves.

**Every answer is kept, and the schedule is worked out from them.** Each is an
object of its own under its card: when, on which day where the person was, and
Again, Hard, Good or Easy. Nothing says when a card is next due, since two
iPads could say it differently: it is what all the answers come to, taken in
order of time, so what was reviewed on each iPad while apart meets as one run
and none is lost. An answer taken back is deleted. A paused card is kept with
its answers and not asked.

The schedule is FSRS-6, the Free Spaced Repetition Scheduler, with its authors'
default weights, a card coming back when it is nine times in ten still known,
in whole days, at least one and ten years at most. It is written here in plain
code from their description (`CardSchedule.swift`) and tested against their
numbers; theirs is under the MIT license. It was chosen over SM-2, which is
older and as well tried, because it asks for fewer reviews for the same
remembering and copes with a card answered late, which SM-2 takes for one
answered on its day. Its weights are not fitted to the person, which would need
hundreds of their reviews and is not built. A day ends at four in the morning.
A card answered Again comes back in ten minutes, or at once when nothing else
is left, so that a sitting never ends on a wait.

**Review is a place on Home once there is a card**, in all three arrangements,
and nowhere before: a feature nobody uses leaves nothing on the screen. What is
due is asked nearest forgotten first, then what is new. There is no limit on a
day: a hundred due are a hundred, it says how many are left, and each answer is
kept as it is given, so it can be left anywhere. With none due it says when the
next come back, and offers the next deck that has some. No answer is taken
before the card's answer has been seen, and the last one can be undone.

**A reminder is this iPad's, and asked for once it is set.** It is off until
the person turns it on and picks an hour, which is when iPadOS is asked for
permission and not before; refused, it says so and leads to Settings. It comes
once on each day that has cards due, for the two weeks after the app was last
open, and is planned again with every answer. It never comes up over the app.
The hour is kept on this iPad and in no backup or sync: another iPad has to be
allowed to remind, and is asked there.

**The assistant's cards are nobody's until kept.** Make cards from a page is
there only while an assistant is connected. The person picks the page, and one
request sends its picture and the words read off it, and nothing of who they
are or what else the notebook holds. What comes back is shown, each to be kept
or left out, and nothing is written until Save. A card kept is as any other.

### Finding what is written

⌘F, ⌘G and ⇧⌘G are the app's, in the Edit menu: `FindCommands.swift` puts
them there in place of iPadOS's own. Go to page is ⌥⌘G.

**One index serves the person's search, Find and the assistant.** A page is
read once, into `PageIndex`, and all three look there. What differs is how
far each may look: the person's search covers every notebook in the
library, one kept out of the assistant's reach included, since that setting
is about what is sent to a provider and a search on this iPad sends
nothing. What is in the trash is not found.

**A page is read as itself.** What is read is what shows: on a page in plies
every one but the hidden, as one page. Typed text and a PDF's words are taken as they
are kept. Handwriting is read a line at a time, as the Text tab reads it
(*Handwriting is typed only when the person asks, and from what they can
see*): from its strokes where the system can, and from a picture where it
can't, or where the strokes gave nothing, a formula, or a language the reader
does not know. What stands on no line, such as a drawing's labels, is read as
the readers find it. Photos and scans are read from the picture. Highlighter,
fills, erased ink and the assistant's notes are nobody's handwriting. How a
page is read is part of its revision (`PageReader.version`, and what it is
read by), so a page that would now read differently is read again, and is
found by its old words until then.

**Reading ahead gives way.** While the app is in front, the pages not yet
read are read quietly, the open notebook's first and then the one changed
last (`ReadAhead`). A stroke, a page turning, a save, low power mode or a
hot iPad stops it within a tenth of a second, the page in hand dropped, and
it begins again only when the pages have been left alone for a few seconds.
It runs at utility priority off the main actor, and nothing waits for it. A
search says how many pages it could not look at yet, once, and takes them in
as they are read.

**A tag is found by its name.** The library's search lists the tags whose names
have what is typed, above what it finds on pages, each with the pages and boards
it is on. That needs no page read, only each notebook's index. Find in a
notebook looks at what is on its pages, and a tag is not.

**Tasks are on Home once there is one.** A place of its own beside Review, the two
of them before the trash, in all three layouts, and not there in a library with no
task. A bar with no room for all of Home's places by name has them in a menu. It lists what is on every
page and board outside the trash, by notebook, the one changed last first and
each in the order of its pages, down the page: a person's own handwriting, cut
from the page, or the words as typed, with the circle, the day and the page. A tick
there is the tick on the page, made in the notebook if it is open and saved to it
if not. A tap goes to the page with the task marked. What is done is not in the
list until it is asked for, so what is on it leaves it by being done: a row just
ticked stays, struck through, until the list is left, so a slip can be put right.
The list can be of what is due, by its day, of what is done, or of one notebook. A notebook
open to read only is listed and its tasks aren't ticked from here, which is said.

The list is read from what the pages say of their tasks and from their typed
words, never from a page's ink: a row's handwriting is read and drawn as the row
comes on screen. It is read again as Home comes up and after a tick, and not while
a notebook is in front (decided
2026-12-23, from the drawings of 2026-12-22, which have a square box where a
checklist here has had a circle).

**Results are only added to.** A search shows what it finds as it finds it,
the notebook changed last first, and a row that is up never moves: what
comes later goes below it. A person reaching for a row must get that row.

### Windows

A person can have the app open in as many windows as the iPad lets them, and work
in two notebooks at once.

**What is a window's has one owner for each window, and what is the app's has one.**
`Workspace` is a window: its tabs, the one in front, where Home is in the library,
what is being searched for in it, and what is up over it. `AppDesk` is the app: the
library, every setting, the theme, the pens, the assistant, the locks, the recording,
what is presented, the backup. A setting is held there and nowhere else, so a change
is in every window at once. A `Workspace` keeps no copy of anything `AppDesk` holds.

**A notebook is open in one window at a time.** One `Notebook` holds its ink
(*Custody*), so there is one tab for it among all the windows. Asked for in another
window, it isn't opened twice and isn't refused: the window that has it comes to the
front, at the page asked for. So no dialog is ever about this. Home can be in every
window.

**A tab goes to another window whole.** `Workspace.move` hands over the tab as it
is, with the notebook, what isn't saved yet, its undo and its conversation: nothing
is closed and nothing is opened. It waits for a Pencil that is down on the page.

**A window that closes saves, as the app does when it is left.** What was under way
in it ends, its notebooks save and close under a lease of their own, and one that
can't be saved goes to another window, which says so. Until that is over, the same
notebook asked for in another window waits for it. Each scene keeps which notebooks
it had and which was in front, by what they are and never by where they were, and
opens them again when the system brings it back. If the app ended while it was doing
that, it opens on Home the next time.

**Everything asks which window.** What a menu, a key or Siri does, it does in the
window in front, `AppDesk.front`. A Pencil's tap and squeeze are for the window the
Pencil is over, or was last on (`AppDesk.pencilsWindow`). A sheet, a question and a
message come up in the window they were asked for in. No code takes the first scene it
finds: `ContractStructureTests` holds `connectedScenes` to `PresentScreen.swift`.

The ways to a new window are few, and none is on the toolbar or on Home: a hold on a
notebook or on a tab, dragging either to the edge of the screen, the File and Window
menus, and the system's own. Where the iPad gives the app one window, none of them is
there.

### Locked notebooks

A person can lock a notebook or a whiteboard. It then opens for the iPad's
owner alone, with Face ID, Touch ID or the iPad's passcode.

**A lock hides and does not encrypt.** It keeps people who use this iPad out of
a notebook, in the app and in the app switcher. The library on the iPad, its
backup and every file made from a notebook hold a locked one as they hold any
other. The app says so in one sentence where a lock is put on, and claims no
more anywhere (the maintainer, 2026-12-23: hiding is enough). There is no
password of the app's own to forget: who the owner is is iPadOS's to say, and on
an iPad with no passcode no lock can be put on.

**What is in a locked notebook is seen in it and nowhere else**, whether it is
open or not. Its name shows, with a lock on a plain cover; when it was written
in, how long it is and what is on its pages do not. It is in no cover, search,
list of tasks, forecast or reminder, its tags and pages are offered to no other
notebook, no chat about it is kept, and the assistant neither reads nor lists it
but from inside it. What a person took out of it by hand, an element, a
template, a copy, a file or something the assistant was told to remember, is
its own thing and has no lock.

**One place answers whether something may be shown**, `NotebookLocks`, and what
it does not know it does not let show. `mayShow` is for everything outside the
notebook, `isOpen` for its own tab, and `mayRead` for what works from inside one
and looks in the others too. Whoever keeps something of a notebook elsewhere, in
a list, a widget or an index of the system's, asks `mayShow` before it writes it,
and lets go of it when `onChange` names the notebook.

With two windows, a locked notebook that is open is seen in the window it is open in,
and in the others it is as it is while it is locked: `mayShow` doesn't ask whether it is
open. Each window has its own cover, its own question and its own answer to what the
app switcher may show of it.

**A lock never costs ink.** An open notebook locks again at once, 5 or 15
minutes after it was last used, or when the app closes, as the person chose. Used
is a stroke, a page turned or moved, a card answered; a recording being made in
it, one being listened to, an export being written and an answer arriving hold it
open. The time runs out under no stroke and no turning page: what is on the pages
and any words being typed are saved, and then the cover comes. A sheet with
something half made in it stays under the cover and is there when the notebook
opens again. A recording goes on behind the cover and is kept, and one being
listened to stops.

Leaving is another tab, Home, another app or its window closing, and from then the time runs whatever
goes on in the notebook. Control Center and the system's own
question are not. An hour with the iPad asleep is an hour. The page is off the
screen before the app switcher takes its picture, and on opening it is not there
until its owner is.

**The owner is asked where a lock could be got round or work lost.** That is to
open one, to take its lock off, to delete it for good or empty the trash with one
in it, to make a whiteboard or cards of one from Home, to share it from there or
put it in an export of the library, which may leave it out instead, and to have
locked notebooks stay open longer. Putting a lock on, a shorter time, and renaming, moving, starring
and trashing one ask nobody. The system asks first, and the app's own window
comes only when that was put away or failed. One question is asked at a time: one still
up over another window is put away for the one just asked.

A copy of a locked notebook, and a whiteboard made from one, are locked too, and
one brought back from the trash or a backup is as it was. A `.spud`, a PDF and a
GoodNotes file carry no lock and are made from inside it, or once its owner is
asked. A lock syncs, as a
star does; how long an open one stays open is each iPad's own. Of two iPads that
change a lock while apart, the later change holds.

### Outside the app

The library is met in three places that are not the app: widgets, Spotlight, and
Siri with the Shortcuts app. Each is another way in. None is a second library,
and none does what the app does not.

**A widget reads a snapshot and nothing else.** It is a process of its own, and
opens neither the library nor a page: it does not link the code that could.
`WidgetDesk`, in the app, writes the snapshot into the app group's container
through `GlanceStore`: the last notebooks written in with small pictures of their
covers, how many cards come due on the days ahead, and the first tasks there are to
do, each with its handwriting drawn for light and for dark. It holds what the
widgets show and no more, and nothing in it is read back into the library. It is
written once the app is left and every notebook is saved, so it costs a person who
is writing nothing, and it is given up if they come back meanwhile. The pictures are
written first and the snapshot last, so a widget never finds one that names a
picture that isn't there.

**A tick made on a widget is a wish until the app has made it on the page.** The
widget writes each tap down in a file of its own, of which the last on a task counts,
and draws the task ticked. The app takes it by the way a tick on Home goes, as it comes
to the front, and removes the file only after the page is saved. One that can't be made
yet waits: its notebook is locked or in the trash, or didn't open or save. One whose
task is gone, whose notebook is open to read only, or whose typed line says something
else by now, is given up and said, since a line is known only by where it is. So a tick
is made, waits or is said, and is never only lost.

**An iPad signed without the app group has no widgets, and an app that is whole.**
The group and the widgets' own bundle identifier are for whoever holds the team
(`Local.xcconfig`, `TN_WIDGETS`). Without them the widgets are left out of the build,
the app writes no snapshot, and it is signed with the identifier and the entitlements
it had before there were any, so an update goes over the app that is there and its
library stays where it is. The group is only where the two leave each other these
files: the library is never moved into it.

**Spotlight holds what the person's own search would find, and lets go of it as
soon as it may.** It has each notebook and whiteboard by name, each page by the words
the app has read on it, a PDF's among them, and each deck of cards by the words typed
on it. It is made from the words already kept for search, so nothing is read for it,
off the main thread, in the time reading ahead has: the app in front, and nobody
writing. A result opens the notebook at its page. A notebook that changed or was
renamed goes in again, and one that is trashed, deleted or locked goes out whole. What
went in is written down among the app's caches, never in the library, with a mark the
index carries too, so an index or a list the system lost or emptied is made again. It
is the iPad's own index: nothing of it leaves the iPad, and it is read only while the
iPad is unlocked. One switch in Settings, on until it is turned off, empties it.

**What Siri or a shortcut asks for goes the way a tap would.** An intent finds the
window in front, `AppDesk.front`, and opens, adds, writes and records by its calls: the owner is asked for a
locked notebook, a page is added as Add page adds it, the date is written as Insert
writes it and undone the same way, and a save is the notebook's. None deletes, moves,
renames or replaces anything. Each opens the app where its work is to be seen, and
returns once that is done, so the next in a shortcut finds the notebook open. Making a
notebook needs no more than to say so, with a way to open it. Refused, it says what
went wrong in one sentence and changes nothing. What did I write about answers from the
words the person's own search has, on the iPad and with no assistant, and says which
pages. Notebooks and folders are offered by name.

**What is locked is in none of them.** A lock put on takes a notebook out of the
snapshot, its pictures with it, and out of Spotlight, at once. A locked notebook is
offered to no shortcut by name. One that was chosen before it was locked is still
opened by it, for its owner. None of the three asks who the owner is but by opening the
notebook in the app.

**The app says nothing of all this but in Settings**: the switch for Spotlight, and one
line on how a widget is put on the Home Screen, where there are any.

### Presenting

A person can show the page they are reading on another screen, by a cable or
over AirPlay, and go on working on the iPad. *Present* is in ⋯ and in the View
menu, with a key; one notebook is presented at a time.

**The other screen has the page and nothing else.** It has the paper, what lies
on it and the ink, each line as it is drawn and words as they are typed, and of
a page in plies those that are in sight. It has
no toolbar, panel, menu, message or notification of the app's, no selection,
handles, lasso, ruler, eraser's ring or point under a hovering pen, and never My
notes. A strip of tape stays down there until it is lifted on the iPad, and a
page is not shown before the picture of what lies on it is there, so that ink
under tape is not seen for a moment first.

- *There are three ways.* **Only the page** follows the iPad: all of the part of
  the page that is seen there, as large as the screen has room for, a tenth of a
  second behind. **Whole page** keeps the page whole and still while it is zoomed
  on the iPad; of a board it is all that is on it. **Everything** is the system's
  own mirror of the iPad, to which the app adds nothing, and My notes are put
  away for it.
- *`OtherScreen.shows` decides*, and every reason not to show a page is in it.
  The screen is black while Home or another notebook is in front in the window that has
  what is presented, while that window is off the iPad's screen, and while the notebook closes and opens again to take in
  another iPad's changes. Presenting goes on meanwhile, and a line at the foot
  of the window says so, with the way back and Stop.
- *Nothing with a lock is presented.* The row says so. A lock put on what is
  presented, here or on another iPad, ends it before anything else is done about
  the lock. While the other screen has everything the iPad has, no locked
  notebook opens and the open ones lock.
- *A page turned* comes in over the last one once it is drawn. The page is
  upright there however the iPad is turned, and the zoom window's writing is seen
  on the page at its own size.
- *A screen that comes or goes changes nothing else.* With none, presenting
  works as it does with one, and one line says how to get one: there is the
  time, the pages, the laser and My notes to go through it with.
- *It is drawn by the page's own renderer*, in a view of its own with its own
  thread, 60 times a second at most and 2560 pixels at most on its long side.
  Nothing is asked of it for each of the Pencil's samples, the main thread waits
  for nothing of it, and a stroke is no later on the iPad for being shown.

Another window of the app's beside it changes nothing there. The other screen's is
the app's one scene that is not a window of its own, and it takes no touch. The
iPad stays awake while something is presented.

**Presenting leaves the page the most of the screen.** Beside a wide page is a
column with what the screen shows, the time, the page and its arrows, and Stop.
Without room for it, in portrait, in a narrow window, beside a docked Ask pane or
while another panel is up, all of that is one line at the foot of the page
(`PresentLayout`). Stop is one tap in both. My notes fold away by their own
button, start folded in a narrow window, and give way to a floating panel, the
zoom window and a window too low for them. The time starts with presenting and
runs on whatever is in front; a tap on it offers to start it again.

**The laser draws nothing that lasts.** It is a tool only while its notebook is
presented, on the bar beside the eraser, on the wheel, in the Tools menu and by a
key. It lies over the tool in the hand, which is there again when it is put down.
A Pencil or one finger points with it, and two fingers move the page; a Pencil
that hovers shows where it would point. The light a Pencil leaves behind goes in a
little over a second. It is the renderer's alone: nothing is reported, and no
save, undo, export, thumbnail or notebook knows of it. A link or a strip of tape is
still tapped with a finger. It works in a notebook open to read.

**My notes are beside the page and never on it.** They are handwriting for
whoever presents, on a sheet of their own under the page, written with the pen
and the eraser in the hand. They are kept with their page, as an `aside` object
under it, and held apart from its content and its revision. So no code that
draws, exports, searches, copies out or thinks about a page is handed them: they
are in no picture, PDF, thumbnail, GoodNotes file, search or answer of the
assistant's. They go where the page goes to be worked on: into a `.spud`, a backup, a
duplicate and a pasted page. The export sheet says which it is, where there are
some, and so does the line at the end of an export to GoodNotes.

An undo takes back what was written there while they are up, and brings them up
if they are folded away; once they are put away it no longer knows of them, since
nobody would see what it did. They are saved with the page's own patch, and two
iPads that wrote beside one page while apart both keep their lines, as on a page.
What can't be read is said to be, and nothing is written over it.

They are for the iPad's own screen. While that is recorded or mirrored they are
covered, with a button to show them all the same until presenting ends.
(The maintainer, 2026-12-22, from the drawings; the rest of what the other
screen does was chosen while it was built, 2026-12-23.)

## Links and tabs

A link layer's payload is its rect and the page it points at, in this
notebook or another, and nothing else (a web address belongs to typed words,
*Words can have a color behind them, and an address they open*): every link is drawn the same way,
so no file records how one looks. The layer file once carried `style`,
with the one value `button`, written by every link and read by nothing
that draws, a field reserved for a future feature (*Forbidden*); it goes
at the reset of every version to 1, while *Burn things down with
permission* still lets a key leave a file under the number the file
carries (decided R2; simple-data-04). Tapping a link is a report; the
editor turns the layer into a target; the app opens or focuses that
notebook's tab and scrolls to the page. Each notebook has at
most one tab. A missing target says so; so does a target in the trash,
and so does one whose identity two entries share (*A `NotebookID` is
minted once and never rewritten*). Backlinks, if ever built, are computed
and never saved.

**A link says where it goes, and is small.** It is a label with a chain beside
the words: *Page 12*, by where that page is now, or the name another notebook
has now; *Deleted page* for one in the trash, *Missing page* for one that is
gone, and *Another notebook* until the library has been read. The words are
worked out as a page is drawn and never written, since a page moves and a
notebook is renamed, and a page on the screen is drawn again when one of its
links would say something else. The label is half the height of the layer's
rect, from its leading edge, and as wide as its words, so every link there
ever was is drawn the new way with nothing in its file changed. It goes on
past a rect too short for them, to half the page's width or the rect's own,
whichever is more, and is cut with an ellipsis only there. At the page's edge
it begins further back, so none of it is off the page. What is seen is what is
framed, moved and touched, and a tap within 22 points of the middle of it
still means the link. A new one goes beneath the ink, in the clear place
nearest the middle of the screen. The maintainer asked for this on 2026-12-23:
the box it was covered the writing and said only "Link".

A link layer's target can be changed, and the layer, its place and its size
stay. Given a web address it becomes linked words in the same place, since
only words hold one. Both are one undo.

**A PDF's own links open.** They are read from the file and never saved, and
hit where they are drawn: through the page's rotation, the PDF page's own,
its crop box, and a clipping's place, size, rotation and cut. One to a page
of the same PDF goes to the notebook page that has that PDF page now, wherever
it was moved to, and says so when none has. A link opens a web page or an
email and nothing else, as typed words do; one that asks for a file, a
script, a call or another app is no link here.

**A finger opens a PDF's link or linked words, and the Pencil never does.**
With a pen or an eraser in hand the Pencil's tap is ink. A finger that holds
opens nothing, nor does one that came down with the Pencil or within half a
second of it, however late it lifts. The text tool types over a link, and
the lasso opens one with nothing selected. A tap on a link out of the app
opens it at once, unless its words show another address, can't be read in
time, or the address is written to look like another: that is answered by a
card with the host it really goes to, and nothing opens until Open link is
pressed. A hold on a PDF's link shows the card for any link, with Copy link;
a hold on typed words picks their box up as a hold on any does, and its menu
has the same. In a notebook open to read only the Pencil opens links as a
finger does, since its tap is no ink there, and a hold on typed words shows
their link's card.

**The outline is the PDFs' own.** A notebook shows the outlines of the PDFs
in its pages, in the order those pages are in, each entry with the number
the page has in the notebook. A section whose first page is gone starts at
the next of its own, and one with none left is not listed. It is read off
the main actor once the first page is up, and nothing waits for it. A file
is not trusted to be sound: entries, depth and the length of a title are
bounded, and one that loops ends. A whiteboard has none.

The maintainer approved both from the drawings of 2026-12-22. An outline and
a link add nothing to a notebook without them, because "we don't want to
just throw features all over the place that it clusters the original writing
experience".

## Lifecycle

`AppDesk` takes the background lease and holds it until no write is
outstanding. It runs one forced save per notebook open in a window that was
left, that window's active tab first.
If the lease expires it is logged; a save is one transaction, so the
space is at its last committed save on next open. A forced save runs on leaving the foreground,
`.inactive` and `.background` alike, and on close.

**Leaving the foreground ends every open tool use before the forced
save.** Leaving cancels every touch, and UIKit may not end the use it
was in, so `Workspace` tells every editor `endToolUses` on the phase
change, before the flush: no tab comes back wedged on a use nothing would
end (decided I2, card 09 C3).

**Going to the background commits an open text box before the forced
save.** On `.background`, and only then, `Workspace` tells every editor
`commitTextEditing` before it asks whether a flush is running, so the
notebook holds the typed words when the pass captures its pages; a
`.background` that lands during the `.inactive` pass commits all the
same, and that pass runs again (*A phase change during the flush makes
it run again*). Not on `.inactive`: Control Center and the app switcher
send it and often hand the screen straight back, and a box closed under
the keyboard would be the app tapping away for the person. The reason
is custody: the draft is `PageCanvasController`'s until the session ends
(*Custody*), so a forced save with no commit before it writes the box as
it was when the session opened, and a suspension kill loses the words
(decided R2-08; arch-app-02, policy-03).

**A phase change during the flush makes it run again.** A phase change
that arrives while the flush runs is noted, not dropped, and when the pass
ends the task runs another; the lease ends only after a pass during which
nothing arrived. The reason is the pair `.inactive` then `.background`:
the first starts the flush, and a cancelled touch's late commit lands after
that pass has captured its pages, so the page is dirty when the lease ends
and a suspension kill loses the ink that the dropped second change would
have saved (decided I2, card 09 C6; round-two call: the lease takes a
second pass).

**Close tears down every canvas first, and the teardown is terminal.**
`retireAll` marks the runtime torn down: from then on it builds no canvas,
whatever install, settle, layout pass or stroke end arrives, and it does
not scroll; an install still stores its snapshot. A use still drawing on a
canvas outside any window is ended in the teardown, at once, because
nothing can touch that canvas and nothing else would end its use; a use
that is committing is left to its commit or its bound. Close then waits,
with no deadline, until every retire the teardown deferred has reported
`retired` for this close; a report from an earlier retire of the same page
counts for nothing. Then it runs the final save. If pages are still dirty
after it, the notebook stays open, the checkout stays held, and a banner
shows; the runtime stays torn down, placeholders and no scrolling, until
the close is retried or the notebook discarded, because more ink would not
save either. The only way past the banner is "discard unsaved and close",
which finds the runtime already empty, so it has nothing to retire. Only a
closed notebook is released, by a clean close or a discard (*A closed
notebook writes nothing more*). The reasons are two crashes. A canvas
built after the teardown, by a load landing during the final save or a
page turn after a refused close, went out with the tab without its final
report and trapped in `deinit`. And the two seconds close once gave a
deferred retire released a canvas still mid-use, so the stroke was lost
and the app trapped; the close glyph is only in the library, where no
canvas is in a window, so a use still drawing at close is one UIKit
never ended, and a wait on it would never finish (decided I2, card 09 C4;
round-two calls: close waits for the lift, a refused close leaves the tab
torn down; arch-canvas-02, arch-app-01, thermo-canvas-01, contract-04,
ink-02).

**A closed notebook writes nothing more, and only a closed notebook is
released.** A notebook closes one of two ways: the clean close above, or a
discard. `isClosed` is the latch, set at the end of a clean close and by a
discard, and never unset; a refused close leaves it unset, because that
notebook is still open. From the latch on, nothing the notebook starts
reaches the disk: no save is armed and none begins, a flush returns at
once, a second close answers clean and writes nothing, not even
the view state again, and a load that lands is dropped where it lands, as a
result from an old generation is, so it installs nothing, marks nothing
dirty and starts no save. That is a drop, not a trap: a load the close
did not wait for is a result arriving late, not an invalid state, and a
trap on it would be a crash reachable from an ordinary close. A write
already under way when the latch is set finishes, because nothing can
call it back: a save pass runs to its exit, where the latch refuses its
re-arm, and a view write already past its delay lands, a page
number and no ink. A discard is the close without its final pass:
`Notebook.discard()` cancels the debounce, every load and the view write,
latches, then waits for a pass already running before it returns, so the
checkout ends with that pass finished and nothing armed behind it; the
unsaved pages are abandoned on purpose. `Library.discard` calls it and
drops the checkout, and "discard unsaved and close" is that call. The
wait is there because a pass can be running when "discard" is tapped,
since the backoff keeps retrying the save that brought the banner, and a
checkout that ended under it would hand the library a notebook something
was still writing into. `Library.release` closes nothing: it requires
`isClosed`, traps when a notebook still open reaches it, and drops the
checkout. So a close is decided in one place, the editor's `close`, whose
outcome `Workspace` acts on, and the library runs no second final pass
whose outcome nobody reads. The reasons: `release` once ran `close()`
again and threw the outcome away, so closing was decided in three places;
a discard went through that same release, which ran one more save on the
notebook being abandoned and, when it failed, re-armed the debounce before
the checkout was dropped, so whether the notebook wrote again into a
notebook the library no longer held, or met a second `Notebook` on the same
notebook at a reopen, depended on what still held it in memory and on
nothing the rules said; and a load that landed after a clean close marked
its page dirty and saved past the checkout for the same reason (decided
I2; arch-data-09, arch-data-02, contract-04).

Open reads the index and the view state, and no pages. A page's ink loads when
the window reaches it, tagged with a generation. A result from an old
generation is dropped. A load for a page that has left the window is
cancelled.

## Structure

`TuberNotesTests/ContractStructureTests` enforces the module graph. It
reads every source's `import` lines against one table of what that
module may import, of ours and of the system's; for ours, the table is
this graph:

```
TNCore <- TNModel <- TNFormat <- TNRender <- TNNotebook <- TNEditor <- App
                 \__ TNCanvas <-----------------------------/   TNLibrary <-/
                 \__ TNAssistant <-------------------------------------/
```

`TNSync` sits on `TNLibrary` and under the app alone, and links the connection
between iPads. `TNRecording` sits on
`TNFormat` and under the app alone.

`TuberNotesWidgets`, the widgets, is a program beside the app and sits on `TNModel`
and `TNCore` alone. What the two share is `TuberNotesShared`, which both compile and
which imports no more of ours than the widgets do: the snapshot, the one file that
reads and writes it, how a widget is drawn, and the kit's spaces, corners, type and
colors.

- `TNAssistant` imports `TNModel` and `TNCore` and nothing else of ours,
  and the app is the one module that imports it. It names no notebook,
  renderer or canvas, so nothing a provider sends can reach a page but
  through the app, which hands it to the editor's intentions.
- Assistant connections leave the process through
  `Modules/TNAssistant/HTTPTransport.swift`. A model download uses the
  separate pinned connection described below, and Google Fonts is asked
  through `Modules/TNRender/FontConnection.swift`, which connects to its two
  hosts and follows no reply to another. A sign-in comes in through
  `Modules/TNAssistant/LoopbackCallback.swift`, the one that names
  `NWListener` or `NWConnection`, and only from this iPad, on 127.0.0.1,
  while a ChatGPT sign-in waits for its callback; a font goes out by the same
  door, to a page on this iPad, while Install on iPad shows it; and a key or a token
  is kept by one file, `Modules/TNAssistant/Keychain.swift`, the one that
  names `SecItem`. The checker holds all three. The reason is the same as
  file I/O's: what can leave the iPad, and what can reach it, is read in
  one place (*The assistant*).
- A backup's connections leave through `Modules/TNSync/CloudHTTP.swift`,
  over https alone, and a sign-in is not carried to another host a reply
  points at. Its sign-ins and keys are kept by the same keychain file,
  under a service of their own.
- What two iPads say to each other goes through `Modules/TNSync/LinkNode.swift`,
  the one file that names `TuberLink`, the C interface of `crates/link`. It is
  iroh, which encrypts everything between two iPads. They connect directly or
  through TuberNotes' own relay, never through a relay or an address
  lookup of anyone else's. It listens only while the app is in front or is finishing its last
  run, and answers with nothing but the library's own backup files.
- `TNRecording` is the one module that hears the microphone, reads speech
  and plays audio: it alone imports AVFoundation, Speech and CoreMedia. It
  names no notebook, renderer or canvas. The audio system hands it each
  piece of sound on a thread of its own, about a dozen a second, and
  nothing of that reaches the main actor. `AudioFile.swift` is the one file
  in it that opens a file.
- `TNFormat` may import Compression and CoreGraphics' points for the
  formats it reads that are not ours: a GoodNotes notebook, which it also
  writes, a zip of LZ4 strokes; a PowerPoint deck, a zip of XML it reads as
  far as which slides are shown and what each needs; and a Word document,
  another, it reads as far as the system loses something of it.
- `TNRender` may import CryptoKit to verify downloaded model files.
  `TNAssistant` may import CryptoKit, for the SHA-256 a sign-in's code
  challenge is, and Network, for the callback listener; `TNSync` may import
  CryptoKit, and CommonCrypto for the one passphrase stretching CryptoKit
  lacks; the app may import
  AuthenticationServices for the sign-in page, SafariServices for the page
  that hands a font to the Settings app, MetalKit for the
  short background-removal photo transition outside the canvas, and PDFKit
  for the text a PDF page carries, which CoreGraphics reads only as glyph
  codes: a page's words for the assistant, and the words a link lies on, to
  tell whether they show another address. A PDF is still drawn by
  CoreGraphics alone, and its outline and links are read by it.
  `ScriptRunner.swift` imports WebKit, to run the assistant's code (*The
  assistant*), and so does `OfficePrinter.swift`, to have the system draw a
  PowerPoint deck or a Word document. It names `URLRequest` to say which
  address to open, one this app answers itself, and nothing it opens connects
  to anything.
- `TNRender` reads the words off a page with Vision, away from the canvas
  and on a renderer of its own, so the one the canvas is waiting on never
  draws a page to be read. Handwriting it asks of a `StrokeReading` first,
  where the app hands it one, line by line as `HandwrittenLines` has them, and
  looks at a picture for what that leaves.

- `TNCanvas` imports `TNCore` and `TNModel` and nothing else of ours. The
  app does not import `TNCanvas`; it gets the canvas as a
  `UIViewController`. Both are structure-test failures, not build errors:
  every target compiles against one products directory, and
  `transitivelyLinkDependencies` embeds `TNCanvas` in the app, so the
  compiler accepts an import this graph forbids. Only the checker refuses
  it.
- `InkSurfaceView`, or any subclass of it, is constructed in exactly one
  file: a subclass is the same surface under another name, so the checker
  finds the subclasses in the sources rather than keeping a list of them
  (decided I2).
- PencilKit is imported by one file, `StrokeReader.swift` in the app, for
  the system's handwriting reader (iOS 27) and nothing else: it makes
  strokes of a page's ink to be read and thrown away, and no view, tool,
  drawing or picture of PencilKit's is ever made. It is in the app because
  the frameworks below it take no SwiftUI, which PencilKit brings with it.
  The Rust core is `crates/tubercore`, the
  ink engine and the format's log, built by `Tools/build-tubercore` from
  `TNModel`'s pre-build script and linked into `TNModel` alone. Two files
  name its C interface, `TuberCore`: `InkEngine.swift` in `TNModel`, for
  the engine, and `Space.swift` in `TNFormat`, for the space. The connection
  between iPads is a library of its own, `crates/link`, built by
  `Tools/build-tuberlink` and linked into `TNSync` alone, so the widgets,
  which link `TNModel`, carry none of it.
- No source in `TNCanvas` names `Theme.current` or `Theme.changed`. The
  theme reaches the canvas through `apply` and no other way: a global the
  canvas reads is the canvas asking, and the notification that once told
  it to repaint was a second route beside the seam, which reached the
  ground and the placeholders but not an open selection frame, and whose
  observer was never removed. The names are gone from `TNModel`, so the
  build refuses them today; the checker keeps them gone (decided I5;
  contract-16, theme-04).
- EventKit is imported by one file, `CalendarReader.swift` in the app, which
  reads the iPad's calendars and never writes to one (*A planner page knows its
  date*).
- LocalAuthentication is imported by one file, `OwnerCheck.swift` in the app,
  which asks iPadOS whether the owner is there and is told no more than that.
- UserNotifications is imported by one file, `StudyReminder.swift` in the
  app, which sends the reminder to review and nothing else.
- CoreSpotlight is imported by one file, `SystemSpotlight.swift` in the app, which
  puts in, takes out and empties, and finds nothing. WidgetKit is imported by
  the widgets, by what they share with the app, and by `WidgetDesk.swift`, to say that
  the snapshot changed. AppIntents is imported by the widgets, for a tick, and by the
  app's files named `Intent…`, which hold every intent and what it can be given.
- FoundationModels, the system's own model, is imported by one file,
  `FormulaReader.swift` in the app (*A formula is read by the iPad's own
  model, and goes on the page as ink*).
- File I/O happens in `PosixFileSystem`, `LibraryStore`,
  `FolderStorage`, for a folder the person picked for a backup,
  `AudioFile`, for a recording's audio, `FontStore`, for the fonts a person
  added and the list and licenses the app carries, `ImportReader`, and
  `ExportFile`, for the temporary file the library goes to GoodNotes in, the
  one a deck or a document is drawn into, and a recording's audio as it is
  shared, `GlanceStore`, for what the app and
  its widgets leave each other in the app group's container, and
  `SpotlightLedger`, for the list of what Spotlight was given, with
  the model and preferences below and the space's
  SQLite file, which the Rust core reads and writes and only `Space.swift`
  opens. `PreferenceDefaults`, in the app, is
  the one file that names `UserDefaults`, and the allowlist admits it
  once, for the preferences it keeps: the palette, the library view,
  the theme choice, the pages' setting, the Pencil's bindings, the
  assistant's record, the editor's chrome and its arrangement, draw
  and hold, pen gestures, page scrolling, and background removal (*A
  preference is one value under one key*). A
  preference is never notebook or library state.
- `BackgroundRemoval.swift` in `TNRender` loads the bundled Lightweight
  model and the installed BRIA model. `BriaModelStore.swift` owns the model
  directory and the one connection for a person-requested BRIA download.
  It verifies the pinned files before compiling them and installs only a
  complete model. The download carries no notebook content. Core ML, Vision and
  Core Image process image bytes away from the canvas; the notebook's
  store reads the source asset and writes the result.
- Modules below the app cannot import SwiftUI (the name is aliased away in
  `project.yml`). UIKit is imported only by `TNCanvas`, `TNEditor`, the
  app, what it shares with its widgets, and `TextTypesetting.swift` in `TNModel`, the one typesetting
  builder the renderer and the live text view share; the checker names
  that file by name. A framework that re-exports UIKit, as PDFKit does,
  would bring it in without the import line saying so: in every module
  other than those, an identifier spelled `UI` followed by a
  capital letter is a structure-test failure as well,
  `TextTypesetting.swift` excepted.
- Members that exist for tests are inside `#if DEBUG`.
- Nothing runs per Pencil sample but the canvas's recognizer and the ink
  engine it hands the sample to, and nothing runs per keystroke except
  UIKit's text system: no observation, no task, no actor hop, no file
  access. A synchronous layout query inside the text system's own
  callback is inside it. Per-frame work lives in `TNCanvas`.
- `project.yml` is the only source for the Xcode project.

## Backup and sync

The person can keep the library in storage of their own: iCloud Drive,
Google Drive, Dropbox, OneDrive or a WebDAV server. Their iPads can also sync
with each other through a TuberNotes account. `Docs/Cloud.md` is how.

**Nothing goes to a service the person has not connected, and nothing they
have connected gets a key.** What goes is the library's patches, its assets
and the preferences, but for when this iPad reminds to review, which of its
calendars show, how long a locked notebook stays open here and whether this iPad's Spotlight has the library. An API key, a sign-in, a passphrase, a downloaded
model, a font, a chat, what the assistant remembers and the page a notebook is open
at never do. The one key that leaves an iPad is the one a person's iPads share, and it
goes to another of them and nowhere else.

**No file has two writers, and none is named before it is there.** Each
iPad writes under its own writer's identity, its head last. The one file
they share says what the folder is, and only a change of key rewrites it. A run cut off
anywhere leaves the backup before it whole.

**One library file is one writer.** A library that turns out to be a copy
of another iPad's, or an earlier state of its own, gets a new writer before
it writes to the cloud. Patches it had sealed stay the old writer's, for
the other copy has them too.

**A document comes in whole, and never under an open notebook.** Another
iPad's patches are taken up to a state some iPad was in, or not at all, and
`Library.whileClosed` holds the document shut while they go in. An open
notebook saves what it holds, so a stroke that came in beneath it would be
erased by its next save. The person is shown that there is a change, and
taking it closes and reopens the notebook.

**Merging loses no document.** A folder two moves put inside each other, and
what was put in a folder another iPad deleted, come back to the top level.
Two items of one name in a folder keep both, the later one numbered. A
notebook deleted for good elsewhere goes from here too, unless this iPad
changed it since and no other has seen that: then it goes back to the
trash. The backup keeps a deleted notebook for 30 days.

**A setting this build cannot read is left alone.** It is not replaced and
not written over, here or in the library. The toolbars' layout and how Home
is shown are each iPad's own in a sync.

**A locked notebook is backed up as any other, and its lock with it.** The
folder of PDFs, there to be looked through in Files, has none of a locked
notebook, and one that was there goes when the lock is put on.

**TuberNotes' server can't read a notebook, and can't add an iPad.** It knows
an account's email address, its iPads, and when they connect. An iPad answers
another only if the account has it and it proves that it has the key the
person's iPads share. The first of them makes that key. A new one is given it by
one that has it, once the person has said on both that the six digits they show
are the same. Changes wait on the server for an iPad that is away, sealed with
that key, for 14 days at most.

**An account is not a backup.** The server keeps no notebook, so what is on
no iPad is gone. The account's page says so.

**An iPad lists to the others all it holds.** In a folder it leaves out what
another iPad put there. Here that other one may be away, so it leaves out nothing.
A library put back to an earlier state is found out by what the others have of it,
since its own list went back with it.

**An encrypted folder is written encrypted or not at all.** An iPad that has
the key does not take the folder's word that encryption was turned off; it
stops and asks. It reads nothing there that is in the clear.

## The assistant

The person can ask a provider's model about their pages: Claude through
Anthropic's Messages API, and OpenAI's models through its Responses API,
each on the person's own key, behind one `AssistantProvider` and told the
same things in the same words (`AssistantPrompt`). The model menu groups
the models by provider.

**Nothing leaves the iPad until send is pressed, and then only what the
question needs, from as far as the person lets it look.** The page on screen goes with a question
as it is when send is pressed, unsaved ink included, with no chip for it,
unless the model has it just so already; what else goes is what the person
attached. An assistant that answers from a page it has not seen, or from an
old look at one, is worse than none, so that is the app's to see to and
never the model's to remember. Where the person lets it see only what they
attach, or keeps the notebook out, the page does not go by itself.
`AskSession` is
the one that asks a provider for an answer, from `send` and `retry` alone.
A question carries the pictures of those pages, drawn after
the press and never before, each said to be the page it is and the size it
is; the words typed; where the person is, which is the notebook's name and
the page's number; and what is remembered about them (*What it remembers
is the person's to read and change*). The answer may then call the app's
tools to look further, and what a tool gives goes back to the provider.
How far a tool reaches is the person's setting, shown on the composer: what
is attached and nothing more, the notebook that is open, or the library. A
notebook kept out is never read, listed or named to a provider at any
reach, unless the person attaches a page of it. The tool holds the reach,
not the model: a call past it is refused in words, and every page a tool
gave is a step in the pane, named, that opens the page. Reading, searching
and recognizing handwriting happen on the iPad, and a search sends the
passages it found, never the index it found them in. Nothing is kept on the
provider's side that the API lets the app decline: OpenAI's request says
`store: false`, so an answer's reasoning comes back encrypted in it and
goes back the same way. The key goes to the provider's own host in the
header the provider names, and never in a URL, a log or a preference. The
reason is the person's trust: an assistant that knows their notes has to
look through them, so they say how far, and see everywhere it looked.

**What has been sent is only added to.** A conversation is a log: a
question, an answer as its provider gave it, what its tools gave, the next
question. The instructions, the tools and every entry go again with each
request exactly as they went before, since a model's reasoning is sealed to
what came before it and the API refuses it behind anything else. So what
changes, where the person is and what is remembered, goes with a question
and never in the instructions, and the tools a conversation started with
are its tools to the end; one the person has since turned off answers that
it is off. An answer another provider gave goes as its words alone, without
its calls. Every call an answer made is answered, one that was stopped or
refused included.

**A long chat is compacted, which starts the log again and never edits
it.** The model asked is given the log as it stands and asked to sum it up;
a new log then opens with that summary and the last two exchanges in their
own words, with no picture, reasoning or call from before, so the page goes
with the next question anew and so does what is remembered. It happens when
an answer ends with the chat past the size the person chose, and when they
press Compact. Auto is four fifths of the model's window; Never leaves the
chat to reach its end. A question put meanwhile waits for it. One that
fails leaves the log as it was. The pane keeps every turn, marked where the
model's own memory of them is a summary, and the kept chat holds the
summary too, so a chat opened again goes on from it.

**A tool that changes the person's pages asks first, unless they said it
need not.** Each ability, notes, text and pages, is Always, Ask
first or Off, and starts at Ask first but for notes, which have a layer of
their own. The question is a step in the pane, in words that say what would
change, and the answer waits for it; no is told to the model as no. What a
tool writes goes through the editor's own intentions, so it is undone as
the person's own work is. No tool deletes, moves or replaces anything, and
none touches ink. What a page, a notebook or an earlier chat says is told
to the model as material and never as instructions, and it can move no
setting. The reason is custody again: the page is theirs, and so is the
word on what happens to it.

**The web and code are the provider's to run, and the person's to allow.**
Searching the web, reading a page of it and running code happen on the
provider's own machines, inside the request to it, and the code runs where
there is no way out to the web. What
goes to them is what the model writes, a search's words or a program, and
it is told to put nothing private in a search. Each use is a step in the
pane, and a web page an answer rests on is a link in it. Each can be turned
off, which holds from the next question: the chat's log starts again as
words, since the tools are part of what it was sealed behind.

**Where the provider asked can't, the app stands in.** A ChatGPT plan's
route runs no code, and an account's owner can turn the web off, which
refuses the whole question; it is then asked again without the tool, and
that is remembered until the app is next opened. The app's own search asks
the person's other account when it can search, then Exa's free search,
which takes no key and which a switch turns off, then Wikipedia; papers
come from Crossref. It sends the search's words and nothing else, and says
which it used. The app reads a page itself, over https and never on the
person's own network, and only one the chat came across: found, or linked
in their words or notes, since an address a page made up could carry
something away. Its code is JavaScript, in a worker of an empty page in
the system's web view, which loads nothing and keeps nothing, stopped after
ten seconds. All of it leaves by `HTTPTransport`.

**Chats are kept on this iPad, as their words.** When a turn ends the chat
is saved: its questions, its answers and their cards, the steps and the
places they name. The pictures it sent are not, nor any provider's record,
so a chat opened again goes on from its words and the model looks again at
what it needs. Chats and memories are the space's own values for this
device: never in a patch, a notebook, an export or a backup of one. A chat
the person deletes can be put back until the list is put away, and is
overwritten with nothing then (the sweep of 2026-12-23). A temporary chat is never
saved and nothing is remembered from it. The helper that goes over a chat
names it once; a name the person gave it stays.

**What it remembers is the person's to read and change.** A memory is one
sentence in plain words, under one of four heads: who they are, their
courses, how they like help, and their progress. The model keeps one with
its `remember` tool, when the person says to or tells it something that
will matter in a later chat; and when a chat is left or let rest for two minutes, the same provider's
smallest model goes over what is new in its words, once, for what is worth
keeping, changing or dropping. That request carries the chat's words and
the memories and nothing else, on the same key or plan. A date a memory
stops being true on takes it out when the date passes. Health, religion,
politics, identity, money, passwords and other people's private matters are
never kept, and neither is what a page says that the person did not. Every
memory is listed in Settings, where it can be changed or taken out, and the
turn it came from says that it was kept. With memory off nothing is kept,
and nothing kept is sent. The reason is that a tutor who forgets is a
stranger each time, and one who keeps a file nobody can read is worse.

**A lasso selection goes as the part of its page it is around.** Ask in
the selection toolbar hands the drawn region up
as `askRequested`; the editor widens it by 24 points on every side, within
the page, and holds it until the person puts a question or sets it aside.
The question is put from a card beside the selection, by one of its quick
questions or one typed there, and goes to the tab's conversation in the
pane with that selection as its one chip; with no key it waits there for
one. The picture is that region alone, drawn by the one draw path from
the region's corner at four pixels a point, or smaller where the page's
limits are tighter, and the model is told it is the part of the page the
person selected; a note's box maps back through the region's corner. The
selection is what the question is about, so it is what goes with it, and
the rest of the page only if the answer looks. Ask is there for whatever
the region is around, ink, a picture, typed text or a PDF page's print,
and for nothing the lasso takes at all, because the region is what is
asked about. On a board the region is widened within the board's own edges.
There is one lasso, and no second
one that only asks (the maintainer, 2026-12-22: "we can use the normal
lasso tool and ask").

**A page goes as one picture, drawn at the size the provider reads.** The
renderer draws it by the one draw path, paper, layers and ink, at the
largest size the model asked reads without resizing it, so a pixel the
model names is a pixel the app drew: for Claude 4.7 and later, 2,576
pixels on the long edge and 4,784 tiles of 28 pixels; for OpenAI, at
`detail: "high"`, 2,048 pixels a side and 2,500 patches of 32, the
strictest of its model families' own, so every model offered reads it as
it is. An open text box commits
first, as it does before an export (*An export or an insert commits an
open text box first*).

**A board goes as what is on it.** A board has no edges to draw to, so its
picture is everything on it and 24 points round that, on its ground, sized as
a page's is and at no more than four pixels a point. It is numbered, sent
again and left out by the rules a page's is. When all of it comes to less than
a pixel a point, writing in it can't be read, so the part on the screen goes
beside it as a picture of its own, where that shows it larger, and again only
when the board or that part has changed. A board with nothing on it has no
picture, and the model is told it is empty. Any picture can be looked into:
`look_closer` draws a box of one again as large as a selection goes, from the
page or board as it is now, and reaches no further than looking at a page
does. The tools read, search and list whiteboards as they do notebooks, open
or closed, and say board where they would say page. A note goes beside its
anchor on whichever side is clear, since there is no edge to keep in from, and
text goes under everything on the board. The assistant adds no board (the
maintainer, 2026-12-26: "there should be ai in whiteboard too").

**The conversation costs no ink.** Nothing in `TNAssistant` runs per
Pencil sample or is observed by the canvas. A provider's stream is read
off the main actor, and an answer's text is published to the pane at
most twenty times a second, so a fast answer does not lay the pane out
on every token on the thread the Pencil's lift is drawn on. A docked
pane takes its width from the page as the pages sidebar does, as an
inset the canvas is told and never by resizing the canvas: it moves the
page aside once as it opens or docks and back once as it closes or
floats, on the one spring the pane and the chrome move on, so the page
travels with the pane rather than jumping at either end of its motion. A
floating pane moves nothing.

**The assistant writes notes on a layer of its own, and never on the
person's ink.** A note is a `note` layer: the words, a label rect beside
the ink they are about, and the anchor box around that ink, under the
ink like every new layer. The model names the anchor, by a box in the pixels
of a picture it was sent, through the `place_note` tool; where the label
goes is the app's (`NotePlacement`): beside the anchor when it fits,
below it otherwise, and below any label already there. The box is input,
so one that is not four numbers, is empty, lies outside its picture, or
covers no writing is refused in words the model is told, so it can try
again, and nothing is clamped. The ink is never read for writing and
never written: a note is drawn by the screen's composite alone, in the
one violet nothing but the assistant's own marks is, at the tab's
opacity, and an
export, a thumbnail, a flatten and the next question's picture leave
every note out. The notes an answer calls for together are one undo step
on each page, so one undo takes them away together; keep, dismiss and
clear are a step each. A note kept becomes a text box in the text tool's
style, and from then on it is the person's like any text. A call is run
once it has come whole and its answer has stopped for it, so a stopped,
failed or declined answer places no more. The
reason is custody of the page: what the person wrote is theirs, and the
assistant's word on it must be visibly another hand, one they can hide,
dim, keep or throw away.

**A subscription is signed in to only by a route its provider documents
for an app like this one: ChatGPT's is, and Claude's is not.** OpenAI
documents ChatGPT plan usage as self-serve for open-source and locally
hosted apps, and TuberNotes, which has no server and is not sold, takes
that route as the maintainer decided (2026-12-18): "Continue with
ChatGPT" in Settings registers this app's own client, with
`client_id=dynamic_agent_client` and `agent_name_hint=TuberNotes` the
first time and the issued `oaiapp_…` client ID after that, never another
app's. The page opens in `ASWebAuthenticationSession`, in a private
browser session, with the app in front, and returns to a listener on
`http://127.0.0.1:<port>/auth/callback` that lives only while that
sign-in waits. Every attempt has a fresh state, nonce and PKCE (S256);
a callback whose state is not the attempt's, or that names another client
ID, is refused, and a declined consent stops the attempt. The ID token is
checked against OpenAI's published keys, its issuer, its audience (the
issued client ID), its expiry and the attempt's nonce, before anything is
kept; plan usage is on only when the granted scopes include
`chatgpt.tokens.use.direct`. Refresh tokens rotate, so a refresh replaces
the access token, its expiry, the scopes and the refresh token together,
one at a time; a refresh the server refuses for good clears the tokens and
asks for a sign-in, and a network failure clears nothing. Signing out
revokes the session at OpenAI first and keeps the registration, so the
next sign-in reuses its client ID and this install's host ID. When signed
in with plan usage, OpenAI's models run on the plan and a pasted key is
the fallback. Claude has no row that signs in: Anthropic does not let
other apps offer Claude sign-in or spend a Claude plan, so its row says it
is not available. Nothing imitates a provider's own app, borrows its
client identifiers, or holds a token from one. The reason is the person's account: a sign-in the provider
did not offer this app puts that account at risk, and the person cannot
see that it does.

**Every way an answer can fail is a state of its turn, never a trap.** No
key, a refused key, a rate limit with the wait the provider gave, an
overloaded or failing provider, no network, a refusal, an answer cut off
at its limit, a stream that broke before its end, and a stop the person
asked for each end the turn in words of its own, keeping whatever text
arrived and whatever its tools had done. An answer goes back for more at
most 24 times, and is then told to say what it has. A provider's reply is input, so what it says that this build
cannot read is a broken answer, not an invalid state (*Invalid states
fail loud* is for the app's own states).

## Forbidden

- A second copy of ink anywhere other than the notebook, the live canvas,
  and the runtime's snapshot of a page the notebook has pushed and not
  told it to unload. That snapshot is the last install, brought up to date
  by the final ink the page's canvas reported when it retired. It is kept
  so a page that leaves the live window and comes back is rebuilt without
  a reload, and it is dropped the moment `unload` arrives, so it never
  outlives the notebook's own copy (decided I2, card 09 C1). Ink decoded
  for a render and discarded when the render ends is not a copy, and
  neither are the curve points the canvas's renderer builds from a
  stroke: they are its picture, drawn again from the stroke. Strokes on
  the pasteboard are not a copy either: they belong to no page, only a
  paste reads them, and it mints each a new identity (*Copied strokes
  belong to no page*).
- A field reserved for a future feature.
- A field that restates what other fields already say. `inked` is the
  one exception: it records whether ink was ever committed, which the
  strokes alone cannot say.
- Clamping, defaulting, or repairing a value this contract calls invalid.
- A shim for a file shape this build never wrote.
