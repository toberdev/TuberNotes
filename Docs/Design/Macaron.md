# Macaron — the notebook editor's visual identity

Status: decided by the maintainer on 17 December 2026, from the layout
mocks in `Artifacts/layout-mocks/` (gitignored, so in the main checkout
only): `Main` is the editor at rest, `Top-Drag` the toolbar mid-drag,
`Top-Docked` the toolbar docked to a side, and `Editor-Classic-Portrait`
shows the page count. The mocks draw Lucide icons and CSS blur as
stand-ins; the build draws its own icons and the system's own glass, and where
a mock and this document differ, this document is the decision.

It covers the editor's chrome: the top row, the toolbar, the seat, the page
count, the page frame, the ground, the transients, and the theme system
that colours them. It does not cover the library, sheets, or the ink
pipeline. The name is the theme system's, which began with the Macaron
presets; the default look is Slate.

## What it is for

The page is the product, so the chrome gets out of its way. It floats over
the page on frosted glass, in three capsules along the top edge, and it is dense:
44-point controls in 44-point capsules with a point between them, each a
whole touch, so the row costs the page 44 points and no more. The look is a calm control
panel's: a white chrome on a cool grey ground, a slate near-black for the
words, a focus blue for what is chosen. Dark mode is designed as carefully
as light, not derived as an afterthought.

## Principles

These are the rules that generated the values below. When a new element
turns up that this document does not name, derive its treatment from these.

- **The chrome floats on frosted glass.** Everything over the page is a
  capsule or a panel of the system's glass with the chrome laid in it at
  80%: white over a heavy blur by day, the dark chrome after dark. The page
  shows through as light and shape, not as legible ink, so a capsule reads
  as a pane and not a lens. The maintainer chose Frosted over Clear and
  Regular (decided 17 December 2026). Panels and sheets that are not over
  the page keep the plain chrome.
- **Held is the accent's wash, and a bar has one.** The tool in hand sits
  on a wash of the accent, its glyph in the accent, and the wash is rounded
  concentric with the capsule it is in. Every other choice on the bar, the
  width in hand among them, sits on the segment gray, its glyph unchanged
  (`Docs/Design/Feel.md`, *Color and depth*). The active tab is the one on
  the white thumb. The one ring there is goes round the held swatch,
  because a colour cannot be washed.
- **No handle.** Nothing is moved by a grip or a pill. The toolbar is moved
  by its body, the seat by its title strip.
- **Dashed means transient and bodiless.** A drawn thing that will vanish
  (a slot the toolbar could land in, a resize target, a locked object's
  frame) is dashed. A real object being moved keeps its body.
- **The finger never draws. The Pencil never drags chrome.** Both may tap.
  Every drag of chrome is UIKit's pan, allowed the finger and the pointer
  only.
- **One tenant in the seat.**
- **No saving indicator.** A local save is not news: no dot on a tab, no
  badge in the seat. A save that did not land is the red bar, and nothing
  else says anything about saving.
- **Glyphs, not letters.** Every control is one of the app's own icons at one weight. The
  text tool is a glyph like the others, never the letters it types.
  Labels are medium at most, and a label that is not chosen is regular.
- **A theme is five hexes, two mix percentages, a row of seven drawing
  colours and a dark flag.** It cannot reach a number, and it carries no
  ground pattern: the ground is plain.

## Tokens

### Set by a theme

| token | reaches |
|---|---|
| `ground` | the plain ground behind the page |
| `chrome` | the tint in the glass, and the panels and sheets |
| `accent` | the tool in hand, the slot the toolbar will land in, the lasso, a focus ring |
| `secondary` | the second kind of button, and a notice that is not an error |
| `ink` | what every outline is mixed toward, and, unmixed or faded, the words and glyphs on the chrome and the ring round the held swatch |
| `outlineMix` | two percentages, saturated and pale; defaults 42 / 55 |
| `palette` | seven colours a line of handwriting can be read in, the theme's darkest first because that is what people write in; only the app's own pictures of itself are drawn in them |
| `dark` | the one flag that makes a theme dark: the mix target turns toward white, the escape runs to the ground, the seat body and its current row follow, and every glass role steps up (*Dark*) |

**No token reaches the paper's marks.** Every rule, grid line and dot
is drawn in `DrawnPaper.markColor`, one fixed blue-grey that no theme
sets, on a light page and in the paper picker's preview alike, and in its
night twin on a dark page, as every colour on a page is (the Contract's
*A stroke is kept once and drawn two ways*), so the preview shows the
paper you get and a page renders and exports the same wherever it is
opened.

**The ink is what outlines mix toward, not what the hand writes in.** A
stroke keeps the colour it was drawn in, and no module the ink passes
through can name a theme. The colors to write in are the person's (*The
palettes are the person's, and every tool draws from them*, in the Contract)
and the same in every theme; a theme change changes the page only by its
appearance, when the pages match the app: a dark page draws a stroke's night
twin, which the stroke does not keep. Wiring the token to the hand would repaint strokes somebody
already drew the moment the theme changed (decided U3; docs-04).

**No two of the five colours a theme sets are the same hex.** `ground`,
`chrome`, `accent`, `secondary` and `ink` differ in every preset, and a
test over the presets says so by those five names. Each role is a
different thing on screen, and an identical pair takes an identical
outline, so two roles that coincide cannot be told apart. Two roles may sit
close enough that one takes the paper escape; they may not coincide. The
rule stops at the five set colours: the derived `paper` is white whatever
the chrome is, so a white chrome meets it, and the palette repeats a role
on purpose, the ink first of all (decided T3; theme-06).

The default theme, which following the system draws in by day, is Slate;
Slate Dark is the same after dark.

| token | Slate | Slate Dark |
|---|---|---|
| `ground` | `#F3F4F6` | `#111113` |
| `chrome` | `#FFFFFF` | `#1E1F22` |
| `accent` | `#1D6FB8` | `#4B98E0` |
| `secondary` | `#E2A336` | `#E2A336` |
| `ink` | `#1C2024` | `#EDEEF0` |
| `palette` | `#141414`, `#1D6FB8`, `#CE2C31`, `#1F9A73`, `#C96A1B`, `#7A4FD6`, `#60646C` | Slate's: a colour is kept as its day colour and a dark page draws its night twin, so the row is the day's |
| `dark` | off | on |

The other presets (Macaron and Macaron Dark, Neon, Lime, Meadow,
Bubblegum, Enamel) are rows of the same table in `Theme.swift`; none is
named by a view.

### Derived

Never set; computed in `Theme.swift`.

| derived | rule |
|---|---|
| `paper` | `chrome` at full lightness (white in every shipped theme): the chrome's white, which its derivations mix toward. The page's own paper is its appearance's, white or the night paper, and no theme's (the Contract's *A stroke is kept once and drawn two ways*) |
| outline of anything | `fill` mixed toward `ink` at `outlineMix` — 42% if the fill is saturated, 55% if pale |
| outline over the page | `fill` mixed away from the page at the same `outlineMix`. On a light page, the ordinary outline, or toward `ground` in a dark theme; on a dark page, the ordinary outline in a dark theme, or toward `paper` in a light one. An outline come toward the page's own lightness would not be there on the page it marks: the lasso frame's locked line, a page's bookmark. Where the escape fires, the two agree |
| seat body | `accent` taken 80% toward `paper`; in a dark theme, 80% toward `ground`, since the day's mix would be the one near-white panel on a dark chrome |

**The paper escape.** When `contrast(fill, ink) < 1.6` the mix target flips
from `ink` to `paper` at the same percentage. This is how the ink swatch
gets an outline at all, and how Lime's purple, nearly as dark as its ink,
keeps one. After dark the escape inverts with the mix and runs to the
`ground`, because a dark theme's ink is a light colour: a near-white fill
sent toward the ink would land on itself.

Macaron's results, the fixture `ThemeTests` checks a build against:

| fill | outline |
|---|---|
| strawberry `#FF6A8C` | `#9B4558` |
| vanilla `#FFB347` | `#9B6F30` |
| pistachio `#DFF3C8` | `#6E7763` (pale, 55%) |
| white `#FFFFFF` | `#7C7C7C` (pale, 55%) |
| sky ink `#5BA8E8` | `#3C698E` |
| seat body `#FFE5EC` | `#8C7078` |

### The glass's roles

Derived in the app's kit (`MacaronKit.swift`) from the five colours, most
a step stronger after dark, where the glass is dark and a tint that reads
on white is lost. Every surface of glass comes through one modifier,
`frostedGlass(in:)`: a capsule of controls is `GlassCapsule`, and a
panel floating over the content is `glassPanel()`. A pane that takes room
from the page, the pages sidebar or the docked Ask pane, is no glass: it
is flush, on the chrome's surface, with a hairline along the page.

| role | by day | after dark |
|---|---|---|
| tint in the glass (Frosted) | `chrome` at 80% over the system's regular glass | `chrome` at 80% over the system's regular glass; any lighter and dark glass over the white paper comes out a light grey under light glyphs |
| edge round a capsule | `ink` at 8% | `ink` at 14% |
| shadow outside a capsule | black 12%, blur 9, down 5; carried, black 18%, blur 13, down 8 | black 40%, blur 9, down 5; carried, black 50%, blur 13, down 8 |
| wash under the tool in hand | `accent` at 16% | `accent` at 24% |
| glyph of the tool in hand | `accent` 20% toward `ink` | `accent` 25% toward `ink` |
| track the tabs sit in | `ink` at 7% | `ink` at 10% |
| active tab's thumb | `paper` | `chrome` 16% toward `ink` |
| ring round every swatch | `ink` at 14% | `ink` at 30% |
| a slot's dashed line | `accent` at 85% over `accent` at 6% | the same: the ink after dark is near white, and a slot over the white paper drawn in it is not there |
| the slot it will land in | `accent` dashed 2 wide over `accent` at 16% | `accent` dashed 2 wide over `accent` at 24% |

Words and glyphs are `ink`; a tab not chosen is the muted words, `ink`
30% toward `chrome`, or less where 30% would put them under 4.5:1 on any
surface words sit on (the chrome, the panel, the hover and segment grays,
the ground), so muted words read in every theme (`Docs/Design/Feel.md`,
*Color and depth*). The gray surfaces are the chrome mixed toward the
`ink`, carrying whatever of the ground's tint the chrome lacks, so a
white chrome's grays keep the ground's temperature. A control that cannot
act is drawn at 40% opacity, the same for a glyph and a colour.

### Fixed by the design (no theme can touch these)

| what | value |
|---|---|
| capsule | 40 across the short side in the library, 44 in the editor (*editor*), a full capsule, 1 between controls |
| control | 32 × 32 in the library, 4 of glass round its run; a swatch's control is 28 along the run |
| highlight | concentric with the capsule: radius 16 in the library, its radius 20 less the 4 of glass, and in the editor 18, its 22 less the 4 from a cell's edge to its wash (*Corners*) |
| panel | radius 20, the capsule's, so a 32 control 4 in from its edge is concentric with it (*Corners*) |
| tab | 28 tall on a track 2 in from the control, 8 either side of the name, at most 180 wide |
| swatch | 20 across; held, 16 inside a 1.5 ring in `ink` with the glass between |
| divider | 1 × 18, 4 either side |
| margins | 16 from the screen's edge; 8 at least between capsules; the row 8 below the system's strip (*The top row*) |
| glyphs | the app's own icons at 17 points, regular |
| labels | 13 points, medium for the tab that is open, regular for the rest; a count at 13 medium in figures that do not jump |
| dashes | 5 on / 4 off, 1.5 wide |
| editor | every control on the editor's chrome, in both layouts and the strip: a cell of 44 × 44, a whole touch, in capsules of 44 with no glass at the run's ends; the held wash 36 inside its cell; tabs 32 on a track of 36, their touch reaching the cell's 44; a swatch's cell 44, the swatch 24, held 20; dividers 20; glyphs at 18. Nothing on it takes a touch smaller than 44 (*Feel*, decided 18 December 2026, from the maintainer's run on an iPad, where Classic's 28-point controls missed) |

The panels and sheets keep the control panel's kit: a 1-point ring of the
ink faded, 34-point controls at radius 8, the system face at medium and
regular.

### Corners

**Corners are concentric, and the kit names every one.** A shape laid
inside another, some inset in from its edge, takes the outer radius less
the inset, so the two curves run parallel; a ring or a track round a shape
takes its radius plus the gap. The numbers live in one place,
`MacaronRadius` in `MacaronTokens.swift`, which the widgets draw with
too, and a view names one of them or derives one from them, never a
number of its own. The maintainer, on 2026-12-18: "either fix the pill that the buttons sit on, or the buttons
themselves, and it needs to be consistent across the app."

| corner | radius | why |
|---|---|---|
| popover | 26 | the system's on iPadOS 26, which the app cannot set |
| group in a popover | 14 | 12 in from the popover's edge, which is also where a popover's content begins, clear of its corner |
| sheet | 28 | set by the kit on every panel it presents: a control's 8 and the 20 in from the sheet's edge |
| pane of glass | 20 | a capsule of 40's own, so a 32 control 4 in is concentric with it |
| tray, and its card | 12, 8 | Slate's recessed tray holding a white card 4 in |
| control | 8 | a button, a field or a chip on a flat surface, away from any corner |
| tile | 6 | a row in a panel, a slider's thumb, a recent card's page |
| capsule | half its short side | and anything inside one is a capsule, or a circle concentric with it |

Nothing is clipped by its parent: a thumb's ring and shadow, a held wash
and a glass edge are drawn inside whatever clips them, with room for
their reach.

## The objects

### The top row

Three capsules of glass along the top edge, 8 below the system's strip:

> home · pages · the open notebooks — the toolbar — undo · redo · ask

That is the row a fresh install opens on, and the person's to rearrange
(*Arranging the chrome*); what follows describes it as it comes.

**The row keeps clear of the menu bar.** On iPad the menu bar is revealed
by a swipe down from the top edge, or the pointer at it, and comes down in
the status bar's own space (Human Interface Guidelines, *The menu bar*), so
a control in that strip is a tap the system can take for the swipe. The
strip is the window's top safe area, 32 on iPadOS 26.2 with the status bar
showing, portrait and landscape; with the status bar hidden the safe area is
0 and the menu bar still comes down over the same 32, so 32 is the floor.
The toolbar's top slot, the seat and the banners hang from the same line
(decided 18 December 2026, from the maintainer's first run on an iPad, where
the row sat inside the strip). Those are the page's own banners, a save or a
change that didn't land. What the app has to say (something couldn't be read,
an import and how far it is, a notebook changed on another iPad) is at the
foot, over the keyboard and the recording's capsule: along the top it covered
Home, the tabs and Undo until it was closed.

The left capsule is the way back to Home, then the pages, which opens the
pages sidebar at the leading edge and is held while it is out, then the
open notebooks, in a segmented track with the one open on the white thumb.
The pages button is at the leading end because the sidebar it opens is
(pages-canvas, 18 December 2026). The right capsule is what
is reached for all the time and not on the page: undo and redo, then
asking about the page. The toolbar is the centre one while it is at the
top.

**Share is in the document menu, not on the row.** It is done to the
whole notebook, now and then, and the row keeps what is used constantly
(the maintainer, 18 December 2026). A tap on the open tab brings the
document menu out of the tab (the
maintainer, 22 December 2026): the page's picture and number, with Share
beside them; Bookmark, Copy, Rotate and Template as four tiles; Go to page;
Delete items, Clear page, Move to Trash and the pages in the trash; the
notebook's own pages; and the settings every notebook shares. A row that
needs more pushes its page in from the side, and the popover takes that
page's height on the same spring. Share closes the menu and opens the share
panel off the same tab, a popover pointing at it, where the range is chosen
and the file made, shared and printed. Classic's tabs do the same.

The tabs sit at the leading edge and the actions at the trailing one, and
the toolbar sits between them with the two gaps either side of it even, in
portrait and landscape alike. The tabs get the room the other two leave and
no more than they need; when the toolbar is parked anywhere but the top,
they take its width too. Each tab is as wide as its name, up to 180. A tap
on a tab opens it, and a tap on the tab already open asks for the document
menu, as a tap on the tool in hand asks for its settings.

**Where the three do not fit across, the toolbar has a line of its own.**
With the tabs at their least and the actions beside them, a toolbar longer
than the room left goes on a second line under the row, centred, 8 below
it, and the tabs take the width beside the actions. On an 11-inch iPad that
is portrait; landscape holds all three.

**When the tabs outgrow the room, the person's choice answers, and until
they do, neither shows.** The two answers are a setting, because the
maintainer asked that a person choose either (18 December 2026), and the
switcher is the one a fresh install opens on until one is decided:

- **The switcher.** The tabs capsule keeps Home, the pages, the notebook open
  on its thumb, and beside it how many are open, on the accent's wash with
  a chevron. A tap on the count opens a menu of frosted glass listing every
  open notebook, the one in front on the thumb, each with the page it is
  open at and its close, then *Close the other six*, spelled, and *Open
  from Home*.
- **The strip.** The tabs capsule keeps only Home and the pages, and a second
  capsule runs the row's width under the top row, holding every tab with
  its close, scrolling sideways when they outrun it, with *Open from
  Home* at its end. A toolbar on a line of its own goes under the strip,
  so the tabs stay together. The pages sidebar and the banners hang under
  the strip while it is out.

Whether the tabs fit is measured as the row lays them out, so a toolbar
docked away from the top, which gives the tabs its width, can make them fit
again and take either answer away.

### The toolbar

The default row, in order:

> pen · highlighter · eraser · lasso · text · insert · divider · thin · medium · thick · divider · the colours · add

**One pen.** The fountain, ball and brush pens are one button, showing
the kind in hand, and its menu picks the kind; the
highlighter is a button of its own (the maintainer, 18 December 2026:
"we can probably merge all these three pens into one"). The kinds share
the pen's colour and width (the Contract's *The pen is one tool in three
kinds*). Paint bucket is the fourth thing in that menu and has no button on
the row as it comes; one is in the tray (decided 22 December 2026).

**Tape waits in the tray too,** and stands after the highlighter once it is
added. With it in hand the colors on the bar are its own three, with no add
after them and no widths beside them, and a tap on the one in hand opens
nothing. A capsule at the foot of the page, *Show all answers*, then *Cover
all answers*, is up only while the tape is in hand and the page has some
(decided 23 December 2026).

**A shape has a card, and nothing on the bar.** The card is glass, at the foot
of the page or at the top of it when what is selected is at the foot, 560 points
across and as wide as a narrow window less its margins. For a shape it has three
rows, *Fill*, *Border* and *Arrows*; for an arrow two, *Color* and *Arrow*. It
is up while one shape or one arrow is selected and gone with the selection, so
there is no close on it, and it is never up with the panel the shapes come from.
What the selection's own bar has is not on it: words, Duplicate, Lock and
Delete (decided 23 December 2026).

**The Elements panel stands beside the page, or under it.** It is glass with
the kit's largest corners. Where there are 900 points beside the pages sidebar
and a docked Ask pane it is 344 points across at the trailing side, from under
the bars to the foot, and the page moves over to make room; in anything
narrower it is at the foot, with its tabs on the line its name would be on and
one row of tiles under them that goes on sideways, about 180 points tall. The
row is as tall on every tab, and with nothing in it, so the page moves once as
the panel opens and not again as the tabs change. *Mine*, *Shapes* and *Sticky
notes* are its tabs, and it opens on the last one used: at first on *Mine*
when something is there, and on *Shapes* when nothing is. Search is a button
at the top that turns into a field, and looks in all three. Each thing is a
tile with its name under it, drawn as the page draws it in the chrome's own
light or dark. A tap or a drag puts one on the page and leaves the panel up for the next. Holding one of the person's
own gives Rename, Move earlier, Move later and Delete, and dragging it among
the others puts it there, as pages are carried: they make room as it goes, and
its place is a dashed one. *Save what is selected* is the panel's one filled
button, on *Mine*, and gray until something is; at the foot it is the first
tile in the row, *Save selection*. It is a floating panel, so Find, a floating
Ask pane or the zoom window puts it away, and it them; tapping a shape on the
page puts it away for the shape's card (decided 23 December 2026, from the
drawing the maintainer approved).

**A shape's handles are small, and say what they are for.** Its four corners
are the frame's own. On each side, where an arrow meets it, is a round dot 11
points across with a finger's reach round it, which an arrow is drawn from; the
knob that turns it is past the dot below. An arrow has a dot at each end and no
box
(decided 23 December 2026).

**A small dialog asks one thing and is as tall as what it says.** Its title is
the question, one line under it says what will happen, the choice has its name
beside it, or over it where there is no room, and at the foot are two buttons of
one width: Cancel, with a line round it, and what the title asks, in ink. In a
narrow window it stands at the foot and is no taller there. What it starts does
not hold it up: it goes away, and the work shows at the foot of the screen, with
a way to stop it, as an import does (decided 23 December 2026, from the drawing
of the dialog that makes a whiteboard).

**A page on a board is paper on a desk.** Its corners are nearly square, 6 of
its own points, with a small soft shadow under it and a thin line round it, so
it reads as paper on the dots by day, and by night, where the shadow is lost, by
the line. It has no handles and no title till it is picked up (decided 23
December 2026).

**A planner's page is mostly paper.** Hairlines in the color a margin is ruled
in, the hours small and muted outside them, the days' names small with the
number a little heavier, and the dates at the top left at under 10 points, which
leaves the line for a title in the person's own hand. Today's name is in the
page's link blue and nothing else marks it. An event is a block in its
calendar's color mixed into the paper, a fifth by day and a third by night, so
that ink over it reads as it does on the page: its title a little heavier, then
when and where, as many lines as it has room for. All of it grows with the page,
not with the text size, since it is on the paper (decided 23 December 2026, from
the drawing the maintainer approved).

**The Calendars panel is Elements' kind of panel, and as short as its list.**
Beside the page where there are 900 points, 320 across, and under it in anything
narrower. A dot in the calendar's color, its name and a switch, then a hairline,
*Go to today* and *Add an account*. Where today has no page, the first of those
is *Add this week*. Before the iPad has been asked there is one switch and what
it will ask for (decided 23 December 2026).

**Review is one card on the ground, and what to do about it.** The card is a
panel no taller than it is wide, with where it is from in small words at the
top, the question in the middle of the room it has, and the answer under a short
line. Its room is kept for the answer from the start, so that nothing moves when
it comes. Under it is one filled button, *Show answer*, and then four in its
place, each the chrome washed with one of the theme's own red, amber, green and
accent: *Again*, *Hard*, *Good* and *Easy*, with when each brings the card back
under its name. Beside the card, where there are 820 points, is a panel 330
across: the seven days to come as bars, today's in the accent with its number
over it, the decks as rows that say what is due in plain words, the reminder,
and making cards from a page. In anything narrower that is behind a button, and
under 520 points the four answers are two rows of two. A card made from tape has
no line: the strips lift where they lie (decided 23 December 2026, from the
drawing the maintainer approved).

**Making a card is two boxes, side by side.** *Question* and *Answer*, one over
the other in a narrow window, each with the writing that is on it at about its
own size, a wash behind each line, and a place to type under it. A tap on a line
puts it across, and one near a line is that line's: lines lie closer together
than fingers do. *Swap* is the one word at the top (decided 23 December 2026).

**The toolbar is one run drawn from an ordered row of entries, and the
row is the person's.** The container is what changes between lying down
and standing up, never the entries or their order, and a toolbar laid
out another way is another row, not another view: every capsule of the
chrome is drawn the same way, from its place in the arrangement
(*Arranging the chrome*). The tools are the default row,
not a limit, because the toolbar is an open set of tools and pinned
colours, and a limit would make every future entry a redesign (decided W3;
docs-04). Undo and redo are not on it until a person puts them there:
they are the top row's.

**A tap on a tool takes it, and a tap on the tool already in hand asks for
its settings.** The ask is one call from one place, `ToolCap`, with the tool
and the frame of its cap; a Pencil gesture bound to the tool's settings asks
the same way, and a second ask closes what the first opened. The editor
decides what answers it: a pen and the eraser open their menu, a system
popover with the kit's frosted tint laid in its background
(`FrostedPresentation`), so it keeps its arrow and the system's shadow; the
text tool opens what it types with, in a bubble;
the lasso has none. Each hangs off the cap that asked. The eraser keeps one
glyph in every mode, and its mode is chosen in its menu. A tap acts on
lift.

**The three widths are on the bar, each drawn at its size**, in both
layouts, lying down and standing up alike, beside the colours (the
maintainer, 18 December 2026: the widths seen, not behind a control). A
pen's is a short line as thick as the pen draws at the page's real size,
past four points a third as fast so a highlighter's still fits its cell, a
highlighter's faded as its ink is; an eraser's is the ring it rubs
out with. One tap takes one, and the one in hand is on the segment gray,
since the accent's wash is the tool's. A tap on the
width in hand, so a double tap on any, opens that width's size off it, on
a slider: millimetres for a pen or the highlighter, points across for an
eraser. The size set there is that width's from then on, for every tool
that shares its set: one set for the pen's three kinds, one for the
highlighter, one for every eraser (the Contract's *The bar's widths are
the person's*). The tool menus hold no size. A tool with no width dims
them, and they show the pen held last.

**The toolbar's colors are the person's, up to seven, and the same for every
tool.** Each is shown as the tool in hand would draw it on the page in hand:
the highlighter's as its wash on white paper, a pen's as its ink. A tap takes
one, and the one in hand is ringed. A color in hand that is not among them
stands after them, past a divider, until another is taken. Then comes the
palette button, which opens the color menu; so does a tap on the color in hand.
While a tool with no color is in hand they leave the bar, and come back at a
control's pace; the bar keeps their room, so it shrinks about its centre and
nothing beside it moves (`Docs/Design/Feel.md`: hide what can't act). In the
edit mode they stay, to be carried.

**A color is moved by holding it a fifth of a second and carrying it.** Along
the toolbar or a palette it changes places, and the others make room. From a
palette to the toolbar it is on both; off the toolbar, it is in its palette
still, or goes into the first when no palette has it; off a palette and onto
the page, it is gone. Whatever went is said at the foot of the page or the
menu, with Undo. Held and let go without moving, it says what else can be done
with it: Edit, on or off the toolbar, Remove. Every one of those, and each move,
is an action for VoiceOver and the keyboard too.

**The color menu is one popover, and making a color takes its place.** The
palettes are under each other, nine colors to a row and fewer in a narrow
window, each under its name, which is typed over where it is. After a palette's
last color is a dashed plus. It turns the menu into the maker: a chart of nine
hues in five shades, a hue and a shade to slide, a line written in the color and
on its own highlight, and the palette growing at the foot. The popover takes the
height of the one it shows on the pane's spring. Nothing here is a wheel and
nothing opens the system's picker, but *More colors* in the bar over the
keyboard.

**One palette can be kept on the page,** in a small box of glass four colors
across. It is moved by its name, a tap there goes on to the next palette, and it
takes no touch outside itself. It is not there until it is asked for.

**The colors are always in one run: a row when the toolbar lies down and
a column when it stands up. A column of colors inside a lying-down
toolbar is vetoed.** The run shows all of them, fewer down to three where the
bar would run past the room it has, and past that it scrolls along the bar. A
drag that begins on a run that scrolls scrolls it, and never carries the bar.

**The toolbar is moved by its body, with a finger.** There is no handle. A
drag may begin anywhere on it, a tool included; it begins only once the
finger has moved past the pan's own few points, so a tap still lands on
lift, and once it begins the tap under it is cancelled. The Pencil never
drags it.

Four slots, not a continuum:

| slot | orientation | where |
|---|---|---|
| top | lying down | in the top row, between the tabs and the actions, or on its own line under them (*The top row*); in Classic, centred under the bars; where every editor opens |
| bottom | lying down | centred, 16 above the bottom of the safe area |
| leading | standing up | 16 in from the leading edge, centred in the height below the row |
| trailing | standing up | 16 in from the trailing edge, centred in the height below the row |

While it is carried the toolbar keeps its orientation and its size, follows
the finger, lifts 2 points and casts a slightly deeper shadow, and every
slot shows as a dashed outline of the exact shape the toolbar takes there,
in the accent so it holds over the paper and the ground in light and dark.
**It is never turned while it is carried:** glass under a rotation is drawn
over the whole turned layer, the shadow's reach with it, and the capsule
balloons to three times its height (decided 18 December 2026, from the
maintainer's first run on an iPad). The slot nearest where the toolbar's
centre is headed, a tenth of a second of its velocity ahead of where it
is, is filled with the accent's tint, so the orientation it will take is
seen before the finger lifts. On release it lands in that slot: a landing
that keeps its orientation glides there, and one that turns it is placed
at once, since an animation would cross-fade the two runs and stretch the
glass between them. A drag the system cancels lands it back where it was.

Where the toolbar is parked belongs to the window, in memory, for every tab,
and it is not saved: the app opens with it at the top. The Contract names
the preferences there are (*A preference is one value under one key*), and
the toolbar's slot is not one of them.

### The pages sidebar

The one view of the pages: a pane flush with the
screen's leading edge, from under the chrome's foot to the screen's foot,
with a thumbnail of every page two across and the page being read ringed
in the accent. The page moves over to make room for it and sits beside
it, so the pane is flat: the chrome's own surface, a hairline along the
page and along its top, and no glass and no shadow. In Classic, with
nothing floating under the bars, it meets their foot and their hairline
is its top (the design review of 18 December 2026, after *Refactoring
UI*: a shadowed pane of glass said it floated over the page while the
page moved aside for it). The pages button opens and closes it, and is
held while it is out. A toolbar standing on the leading edge stands
beside it, and one along the foot is centred in the room beside it.

A tap goes to a page, a drag puts it somewhere else, and a long press
opens the page's menu, the system's: no chevron under every page. Under
each page is its number, in the accent for the page being read. After
the last page, a tile dashed in the faint ink with a muted plus adds
one: dashed because that page does not exist yet, and not in the accent,
which marks the page being read.

**Its tabs are icons on one track,** 12 above what they show, with no rule
between: the pages, the bookmarked ones, the PDF's outline and the
recordings. Four names don't fit beside each other, so the panel's title
says which is up and each icon has its own for VoiceOver. The outline and
the recordings have a tab only while there is one, so a notebook with
neither shows two. With one tab there is no track. Where a tab would be
narrower than a fingertip, in a narrow window, the title is a menu of them
instead, and its icon stands for a name that doesn't fit.

The outline is a list, each entry with its page's number at the end and a
chevron before it if there are more inside. What an entry opens on is on the
pane's own ground under the rows below, which slide off it. The section
being read is washed in the accent, or the closest entry round it that is on
the screen. An entry the PDF sends nowhere opens what is under it.

**Every page at once is the sidebar widened, not a second view.** The grid
button in its header widens it in place, over the page, to the far side of
the screen or to a docked Ask pane, flat as it was, with as many pages
across as fit, and a second tap narrows it back; the button is held while
it is wide. The page stays where it was under it. A toolbar standing at a
side or along the foot steps away while it is wide, since nothing on the
grid takes ink, and comes back as it narrows. A tap on a page goes there and narrows the sidebar back, so the
page is seen at once. There is no sheet or dialog of the pages (the
maintainer, 18 December 2026, the second walk through the build: "I don't
know why there's two page things").

### Classic

The second layout, for a hand that knows other notebook apps, chosen in
Settings beside the top row (the maintainer's, 18 December 2026).
It is drawn at the editor's sizes throughout, every control a 44-point cell.

- **Two bars, flush across the top**, one band of the same frosted glass
  as every capsule, from the screen's top edge, with the page running
  under it, a hairline between the bars and along the foot, and the shadow
  below. The glass runs up under the status bar, and nothing on it is in
  the system's strip: the tab row begins at the strip's foot and its tabs 6
  further in, so a tab is 6 clear of the strip the menu bar comes down
  over.
- **The tab row, 44 tall:** the library, then every open notebook, each as
  wide as the row shared between them and never narrower than 132, so past
  that the row scrolls sideways and keeps the one in front in view; the
  overflow setting is the top row's, and Classic has no use for it. A tab
  is flat with its close at its trailing end, and the one in front stands
  on a raised rounded thumb. A tap on the tab open asks for the
  document menu, as the top row's does.
- **The tool row, 44 tall:** the pages sidebar, then undo and redo, at
  the leading end, where the free hand is; at the trailing end add a page,
  ask, and more, which holds the page's template and moving it to the trash,
  so the two ends are the same length. In the middle of the screen, **the
  whole toolbar when the row has room for it** beside both ends, so nothing
  floats under the bars (the maintainer, 18 December 2026: the unused
  width of the row put to use); on an 11-inch iPad that is landscape.
  Without the room, the lasso, the pen, the highlighter,
  the eraser, text and insert.
- **Under the bars, 4 below them**, when the tool row has no room for
  them, a capsule of the three widths and the colours, centred, and
  nothing else. The bars are fixed by the design; the capsule is the
  toolbar, carried by its body to the same four slots as the top row's,
  its top slot centred under the bars.

**The page hangs from the bars as it hangs from the top row.** Zoomed all
the way out, the page sits 8 under the bars' foot, or under the capsule
while it is in its top slot, as the top row's page sits under a toolbar
on a line of its own; the pages sidebar and the banners hang from the
same line. Nothing else hangs under the bars at rest, so no band of
ground is kept between them and the page (the maintainer, 18 December
2026, the second walk through the build: "there is this ... gap when you
zoom all the way out between the toolbar", where the page had stopped
under undo and redo's capsule, 56 points below the bars).

Everything the top row does, Classic does: a tap on the tool in hand opens
its settings off its cap, the page count shows whenever the page changes,
and the pages sidebar hangs from the foot of the bars at the leading edge.
The tool row's ends and its middle and the widths and colours are the
person's to rearrange, and so is a capsule under the bars at the leading
edge, which is empty as Classic comes and drawn only when something is
put in it; the tab row is fixed. The tool
row is one order whether the widths and colours sit in it or float, and
the toolbar is centred on the screen while it fits between the ends, and
between them when it does not.

### Arranging the chrome

As iPadOS's own edit modes are, Control Center's and the Home Screen's
(the maintainer, 18 December 2026: "let users be able to have fun,
customize, arrange things around"). *Customize toolbar*, in the menu a
hold on the top row's capsules or on Classic's bars brings out, and in
Classic's More, opens it.

- **The page goes quiet and the controls come loose.** A scrim, black
  at 16% by day and 36% after dark, comes over the page and under the
  chrome, and every
  control that can move wiggles, a degree and a half either way, each on
  its own beat. The chrome stays where it is, so the person arranges what
  they see; only Classic's widths and colours leave the tool row for their
  capsule under the bars, so each place is one capsule to drop on.
- **Every place shows**, an empty one as a dashed outline a control wide
  in the accent, as a toolbar slot is.
- **The tray rises from the bottom edge**: a panel of frosted glass 16
  above the safe area, *Reset* at its leading end, which is *Undo reset*
  until something else is moved, *Done* at its trailing
  end in the accent, and under them what is left out, each a glass cap
  with its glyph and its name, in a run that wraps. Empty, it says *Drag
  here to leave out*.
- **A finger carries one control**, never the Pencil: it lifts out of its
  place into a capsule of its own, 2 up with the lifted shadow and never
  turned, and the controls where it would land make room for it as it
  goes. Dropped in a place, it stays; dropped anywhere else, it goes back.
  A tap on one in the tray puts it back where it comes.
- **Done, or a tap on the page, closes it**, the way it came: the wiggle
  stops, the tray goes down and the scrim lifts.

### The page count

Not shown at rest. Whenever the page changes, by a turn under a finger, a
tap in the pages sidebar or a jump, a small capsule of glass in the
bottom-left corner says where you are, `8 / 18`. It comes as the pages
start to move, rolls to the page nearest the middle as they pass it, and
fades 1.2 seconds after they come to rest. It keeps the corner the chrome
leaves the page: in from the leading edge by the margin, and beside the
pages sidebar or a toolbar parked on that edge; above a toolbar along the
bottom; and clear of a docked Ask pane, which the page gives its width.
It does not show over the sidebar widened into every page (the
maintainer, 18 December 2026, the second walk through the build: "put
the page counter in the bottom left instead of in the middle", and,
since it came only once a turn had landed on another page, "it's not
reliable"). There is no zoom or fit control on the page.

### The page

The paper of the page's appearance, white or the night paper, radius 8, a
1-point ring of the ink faded, on the plain ground, which runs to every
edge under the chrome. Fit-page by default.
Nothing in this design draws on the paper except ink and the transients.

## Ground

**Plain: the theme's `ground`, one colour, with no pattern on it, in every
theme.** A pattern on the ground is one more thing behind every capsule of
glass and every page edge, and the maintainer rejected the grid (decided 17
December 2026). It is one colour on the paging scroll view, so it is one
surface across a page turn.

## Transients

| thing | treatment |
|---|---|
| size bubble | the system's popover in the chrome, its arrow at the width it sets, pointing back at the bar's edge: a pen's or the highlighter's thickness on a slider in millimetres, an eraser's size in points, named (Pen thickness, Highlighter thickness, Eraser size) |
| color menu | the system's popover with the kit's frosted tint, off the palette button, a selection's Color or a shape's card; the text style bubble turns into it. The palettes, and in their place the maker (*The toolbar*) |
| palette on the page | a panel of the frosted glass, 192 across: the palette's name and a close, and its colors four to a row, five rows and then it scrolls |
| insert menu | the system's menu off the insert button, opening out of it, in two groups: what comes in (a photo, the camera, the scanner, a PDF, a recording), then what is placed (a link, the date). *Date and time* says under it what it will write, and *Write it as* is the other ways, each as it would read now. *Add page* follows only where the bars have no Add page of their own. A page's paper is the document menu's, and Paste page too |
| document menu | the system's popover with the kit's frosted tint, off the open tab: groups of 44-point rows on the track's gray, as a tool menu's, under the page's picture and four tiles |
| link card | the system's popover off the link: the site it goes to in the title weight, the whole address under it in the muted ink, then Open link and Copy link; for a link to a page, its number and Go to page |
| link address | the same bubble off the words being typed: one field, Save in the accent, and Remove link when they have one |
| Link to | a sheet, since it is a picker and not a view of the pages: one field that takes a page or a web address, the open notebooks on a track when there is more than one, and the pages as the sidebar draws them, four across or as many as fit. *This page* in the accent stands beside the number of the page being read; the ring and a check mark are the page the link goes to. An address typed is offered over the pages, whole, with the words to put on the page |
| share panel | trays on frosted glass in a popover off the open tab: a tile for this page, all of them and some, each a picture of its pages, and rows to print. A tile brings up the export sheet in the middle of the screen: format cards, the file's name, what goes on the pages, and Export, which turns into its own progress |
| text style | the same bubble off the text tool's cap: sizes, bold, alignment, and the colours |
| tool menu | the system's popover with the kit's frosted tint in its background, off the cap of the pen or the eraser in hand. A pen's: a live stroke, the pen's kind, and every setting the engine reads, and no thickness, which is the size bubble's. The eraser's: its mode, and no size |
| crop | the photo comes up off its page, level, and as large as it fits, on a near-black ground in every theme, with what is cut away darkened, its thirds in fine white lines and a white bracket at each corner, each with a dark edge that shows on white paper. Under it the shapes on the system's segmented control, turn left, turn right and start over, then Cancel, and Done in the ink: in one row, or stacked in a narrow window. A side or a corner is taken from 32 points away, the photo moves under the box when it is dragged by its middle, and at each lift the box comes back to the middle as large as it fits. Done or Cancel puts the photo back where it lies |
| link to a page | a label 22 points tall, in the link blue over a wash of it at 0.13 with round ends: a chain, then the page's number or the notebook's name. No line round it. A finger has 44 points |
| lasso frame | a solid line in the accent over a faint wash of it, and handles of the paper ringed in the accent; locked, the line is the accent's outline tint over the paper, dashed |
| toolbar mid-drag | keeps its body and its size, follows the finger, lifts 2, a slightly deeper shadow; never turned |
| slot | dashed outline of the exact shape the toolbar will take there, radius 20; the nearest filled with the accent's tint |
| edit mode | the scrim over the page, the controls wiggling, a dashed outline a control wide for an empty place, and the tray of frosted glass at the foot |
| control mid-drag | a capsule of its own, lifted 2 with the lifted shadow; never turned |

## Motion

The timings are `Docs/Design/Feel.md`'s, kept once in `Motion`
(`Modules/TNCore/Motion.swift`), which the app's kit and the canvas both
read. The bar's are a press going down (ease-out, 0.1 s), anything coming
to rest (a spring of 0.3 s), the toolbar landing (the pane's spring,
0.4 s), a hold charging (in-out-sine over the 450 ms hold), the edit mode's
wiggle (in-out, 0.14 s each way, over and over), and Reduce Motion's 0.2 s
cross-fade.

| gesture | motion |
|---|---|
| tap a control | it acts on lift, then gives to 90% and comes back |
| hold a color | it comes up off its place to 40 across, over the finger, in 0.2 s; let go, it settles into the place made for it, or shrinks away |
| open a notebook | it grows out of its cover on the flight's spring, 0.5 s, ringed and casting a shadow that fade as it fills the window, over the library dimmed under it; the chrome comes with it over the whole flight, slow to start, so it is mostly there as the page arrives |
| close a notebook | the reverse: the chrome goes in the first half of the flight, the library comes back up, and the ringed card lands in its cover |
| a tool becomes held | the wash fades in under it |
| carry the toolbar | it lifts 2 as it starts; the slots fade in |
| release | it glides into the nearest slot, or, when the slot turns it, is placed there at once |
| open the edit mode | the scrim and the tray come in on the pane's spring, and the wiggle starts; under Reduce Motion they fade in, and nothing wiggles |
| carry a control | it lifts as it starts; the controls where it would land part for it as things come to rest |
| drop a control | it glides into its place, and the place closes behind it |
| close the edit mode | the reverse: the wiggle stops, the tray and the scrim go on the pane's spring |

**A control acts on lift, and the give plays after it.** An action held
back for the animation would land on whatever the tool has become
meanwhile: a swatch and the text tool tapped together would set a colour on
a tool that has none, and the editor traps on that (decided I4;
policy-02). Reduce Motion takes the same path without the animation.
Nothing animates on the ink layer.

## Dark

Following the system is the default, and the glass follows the appearance
the app is drawn in, so a preset chosen by name brings its own: a dark
preset draws dark glass on a light iPad. Every role on the glass is a step
stronger after dark (*The glass's roles*): the shadow, so a capsule still
lifts off the white paper; the edge, so it still stands off the dark
ground; the swatch ring, so the darkest swatch keeps an edge on dark glass;
the wash under the tool in hand. The active tab's thumb is a step up from
the chrome, not white, since a white thumb on dark glass would be the
brightest thing on the screen.

The page follows the app after dark unless the person says otherwise:
the paper turns to the night paper and every colour on it to its night
twin, and nothing the notebook keeps changes (the Contract's *A stroke is
kept once and drawn two ways*). Two places say otherwise, and the
notebook's wins: the pages' setting in Settings, Match the app, Always
light or Always dark; and a notebook's own, Match Settings, Light or Dark,
in the document menu, off the notebook's tab
(`Dark-OptOut`). The chosen segment says which is in force, so the panel
says nothing more (`Docs/Writing.md`, the maintainer's verdict on the
app's text, 2026-12-18). Images and PDF pages are drawn as they are on
either paper.

## What was cut, so it stays cut

- The band, the writing bar's grab pill, and every other handle.
- Keycaps and their walls, and the sunk held state.
- The grid ground, and the ground tile a theme carried.
- The dirty dot on a tab, and the seat's Saving badge.
- The letters Aa as the text tool's glyph; semibold and bold labels.
- A width control that hides the widths behind a tap; the toolbar's
  corners as places to park.
- A column of swatches inside a lying-down toolbar; a run of swatches
  that lengthens the bar past its room.
- A wheel of hue and saturation of our own: a color is made off a chart and
  two sliders.
- Colors that change with the theme, and a set of them for each tool.
- Export on the row: Share is in the document menu.
- A dialog in the middle of the page for anything a button opened: it
  opens off its button, as the system's menu or popover.
- A zoom or fit control on the page; a page count at rest, or in the
  middle of the foot.
- A second view of the pages, a sheet or a dialog: the sidebar widens
  into every page at once. Link to shows them to pick one from, and goes
  nowhere.
- Glass or a shadow on the pages sidebar, which takes room from the page;
  a chevron under every page; the add tile in the accent.
- A tilt on the carried toolbar, and any rotation of glass.
- A track that scrolls when the tabs outgrow the top row: the switcher or
  the strip takes over instead.
- Controls in the system's strip at the top of the screen.

## Verification

The simulator proves layout; only the iPad proves press feel, the drag's
feel, glass over real ink, and that the Pencil does not carry the toolbar.
Each change to the chrome is evidenced by screenshots in light and dark,
portrait and landscape, with the toolbar at the top and docked to a side.
The launch hooks reach each state with no hands: `-TNToolbar <slot>`
parks the toolbar, `-TNToolbarDrag <slot>` holds it mid-drag toward a slot
with the slots showing, `-TNPagePill` shows the page count,
`-TNPagesOpen` opens the pages sidebar and `-TNSheet navigator` opens it
widened into every page;
`-TNEditorLayout classic` and `-TNTabOverflow strip` show a layout and an
answer without saving either, `-TNManyTabs` opens ten notebooks, more than
the top row holds either way up, and `-TNTabMenu` opens the switcher's
menu. A change to
how the toolbar is carried is judged on a recorded drag, slow and fast
(`xcrun simctl io <device> recordVideo`), frame by frame: where it lands
says nothing about what is drawn on the way. The failures to check for each
time the toolbar is touched: a column of swatches inside a lying-down
toolbar, and a carried toolbar drawn other than at its resting size.
