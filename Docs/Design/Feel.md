# How TuberNotes should feel

The maintainer, after using the build of 2026-12-18 on their iPad: "we want
this to feel like an iPad app, not like a web app", "the app is lacking a
lot of animation", and "everything about this app could be polished
further". These rules turn that into checks. They bind every change to the
interface. Where a rule here and a design board disagree, ask the
maintainer.

The sections on hierarchy, color, depth, pictures and motion also draw on
two works the maintainer gave us to review on 2026-12-18: *Refactoring UI*
(Adam Wathan and Steve Schoger) and Emil Kowalski's *Animations on the
Web*. Our digests of them are local, in `Artifacts/design-reading/`. Where
the kit has no token yet for a number given here (the spacing scale, the
text styles, the motion timings), the kit gains one. A view never writes
the number itself.

## Use the system's parts first

- A popover grows out of the control that opened it, anchored to it:
  `.popover` or `UIPopoverPresentationController`, never a card placed at
  a fixed point. A menu is a `Menu`. A choice from a few options is a menu
  or a segmented control in the system's own style.
- Floating chrome over content is Liquid Glass (`glassEffect`, with a
  `GlassEffectContainer` where pieces sit together so they merge and
  morph). The app's glass strength is Frosted (`Docs/Design/`, the
  maintainer's choice). The selection toolbar uses lightly tinted Clear
  glass over the page. Something that takes room from the page is a flush
  pane, not glass.
- Sidebars, split views, sheets, context menus and the share sheet are the
  system's. Don't draw a lookalike. One sheet is presented by the app's own
  UIKit transition rather than the system's: Settings. On a 13-inch iPad in
  landscape the system's sheet widens as it rises, from 972 to 1168 points,
  and nothing turns that off, which breaks the rule that a thing keeps its
  size while it comes in (the maintainer, 2026-12-18: Settings "kind of
  goes from small to big"). It keeps the sheet's dim, corner, shadow and
  pull down to close, and a sheet presented over it is the system's.
- A sidebar has one toggle, in one place, and it stays there while the
  sidebar comes and goes. A split view's own two, one in the sidebar and
  one revealed behind it in the detail as the sidebar leaves, are replaced
  by that one (the maintainer: "it should really be the same").
- A sidebar's row keeps its weight when it is chosen: the highlight alone
  says where you are, and it is the same ink in every sidebar. The system
  bolds the words of a chosen row, so they are drawn by `SidebarName`,
  which doesn't let it (the maintainer, 2026-12-22: "I dont like it when u
  click on it the text bolds").
- When Apple's own apps already show a pattern, start from theirs: Settings
  for settings, Photos and Google Photos for glass over content, Notes for
  page navigation.

## What stays ours

The maintainer, 2026-12-18: use Apple's components and Liquid Glass "but
still keep parts of convoy v6 design system in some parts to still have
something feel a little unique". Convoy v6 is the design that became the
Slate themes. The split: Apple supplies how things behave and the
floating material; Slate supplies the color, the type, the edges and the
surfaces content sits on. A screen built only from stock parts looks like
every other app. One built only from ours behaves like a web page.

What stays ours:

- **The Slate palette.** A cool gray ground, white surfaces, a slate
  near-black for words, and the focus blue only for the tool in hand, a
  selection and focus. Glass is tinted by the theme, never stock gray.
- **Type.** The system font in Apple's text styles, so Larger Text reaches
  our chrome too: caption 2 (11), caption (12), footnote (13), subheadline
  (15), body (17), title 3 (20), title 2 (22) and title (28). Set by
  Slate's rules: medium weight at most for titles, labels and tab names,
  regular for everything else, sentence case, nothing in capitals. Both
  weights read as plain, so hierarchy comes from size, at least two styles
  apart, and from ink against muted, never from weight alone. Use tabular
  figures for counts and dates.
- **Crisp edges, one to a boundary.** Raised surfaces sitting on the
  ground (covers, cards, popovers, the glass capsules) carry a 1-point
  ring of the ink, faded, with a small, tight drop shadow. They don't get
  the system's soft, edgeless look. A boundary gets one edge, never two: a
  card inside a tray drops its ring and shadow, and a white field on a
  white pane takes a fill step instead of a ring.
- **The tray.** Grouped content sits in a recessed gray tray holding a
  white card inset 4 points, with radii 12 and 8, so the corners are
  concentric. Rows inside the card are divided by hairlines, set in body
  text and at least 48 points tall. Use it for Settings groups (iPadOS's structure,
  drawn as Slate trays), the inspector's details, New's tiles and the Ask
  pane's list of notes. The kit holds these radii.
- **One ink-black action.** A screen's primary action (New notebook,
  Create, Send) is a solid button in the ink color. Everything else stays
  quiet.
- **Things carry their mark.** A notebook is shown by its cover, a model by
  its provider's glyph, a color by its swatch, never a bare name where a
  picture fits.
- **Empty states.** The message is the heading, plus one action if there
  is one, and no box around it: a dashed outline means a drop target. A
  line illustration belongs on an empty state only, never beside content.

## Hierarchy and spacing

- Every screen leads with its content. The place's name is the largest
  text on it (title, 28, medium), the library's root included.
- Make one thing louder by quieting the rest. Secondary words are muted,
  not only smaller. A glyph beside words takes their color, and an outline
  glyph never sits beside a solid one.
- Show a thing once per screen, and set a value in one place.
- Spacing comes from one scale: 2, 4, 8, 12, 16, 24, 32, 48, 64. The insets
  that keep corners concentric are the one exception.
- The space around a group is at least twice the space inside it. A label
  sits 4 to 8 points above what it names, and groups sit 24 apart.
- Start roomy and take space away. Density is chosen for the toolbar, not a
  default for Home or Settings.
- A block is as wide as its content, up to a maximum, and never stretches
  to match its neighbor. Reading text (Ask's answers, footers) runs 45 to
  75 characters a line.
- Left-align. Center a line or two at most. Mixed sizes on one line share a
  baseline.

## Color and depth

- The grays are the theme's named roles. A new gray becomes a new role,
  never an opacity written in a view, and every gray keeps the ground's
  cool temperature.
- Words reach 4.5:1 contrast with what they sit on. Faint text is for
  placeholders and disabled controls only: never information, never on a
  tray.
- Color never carries a state alone. A chosen tool, swatch or row also
  changes shape, or gains a ring or a symbol. A bar has one accent wash,
  for the tool in hand; its other choices take segment gray.
- Hide what can't act: the colors while the eraser is held, View and
  Select in an empty collection.
- Elevation says where a thing is: flat (in the page, or recessed), card
  (resting on it), floating (over content) and lifted (in the hand).
  Popovers, menus and sheets keep the system's shadow. Only a thing in the
  hand is lifted, and a pane that takes room from the page is flat.
- Glass brings its own light. Add no highlight or inner shadow to it.

## Icons

The icons are TuberNotes' own, drawn as one set: Marker, which the
maintainer picked from four on 2026-12-22 because libraries of ready-made
icons never satisfied. No SF Symbol or library icon stands in for one.

- A fine even line, 1.5 on a 24 grid, with round ends and round corners,
  and a swipe of highlighter over the part that does the work: a pen's tip,
  an eraser's end, a folder's front. A mark with no such part (an arrow, a
  chevron, a check) has none.
- The line takes the color of the words beside it. The highlighter is the
  theme's accent, thinned; on a folder it is the folder's color, deeper
  after dark, where the marks over it are nearly white. It is the
  line's own color, thinned, in a menu, on a red Delete, and on a filled
  button or row.
- An outline is an icon at rest. The solid star and the solid bookmark say
  the thing is on, and nothing else is solid but dots and Stop.
- A folder's symbols are in the set too (`TuberNotesApp/FolderSymbols.swift`
  lists them), and each has to be told from its neighbors at 20 points. One
  that stands for something technical is drawn as a student would draw it.
- A new icon is drawn in `Tools/icons/drawings.py`, then `Tools/icons/build`
  makes it a symbol, so it takes its size and weight from the font.

## Pictures

- A picture of the app, such as a layout choice in Settings, is drawn
  simplified at the size it is shown, or cropped to what differs between
  the choices. Never the whole screen shrunk.
- Other people's images (covers, photos, PDF pages) sit in a fixed frame,
  cropped to fill, with a hairline inside so white paper doesn't bleed into
  a white card.

## Motion

- Nothing a person asked for waits. The frame after the touch shows it: a
  press state, or the motion starting. No timer stands between a tap and
  its answer. A second tap that means something else acts on what the
  first opened, and never holds the first back.
- Nothing appears or disappears without motion. It starts where the thing
  comes from and leaves the same way: a popover into its button, a panel
  to its edge, a docked pane into its floating form, a notebook into its
  cover. Chrome that enters with a notebook arrives with it.
- What moves for one change moves together, from the same frame, on the
  same spring. The Ask pane, the page beside it and the row above it
  arrive at once; nothing lands a beat later.
- Every move is a spring with no bounce, and interruptible: a second tap
  mid-flight turns it around from where it is, and a view that is leaving
  stays until its motion ends. Bounce comes only at the end of a throw
  that carries the finger's speed, and for the chosen tab's glass bubble,
  and never above 0.15.
- Size sets the time. A control's own state takes 0.18 seconds. A pill,
  banner or small panel arrives in 0.26 and leaves in 0.2. A pane or
  sidebar, and everything riding with it, takes 0.4. A notebook's flight
  takes 0.32, and nothing takes longer than 0.4: at 0.5 opening one was
  "painfully slow" (the maintainer, 2026-12-19), at 0.4 "still a little
  slow" (2026-12-20), and with no motion at all it only "flashes open"
  (2026-12-18). Opacity and color fade in over 0.18
  and out over 0.12. A press goes down in 0.1 and comes back in 0.3. The
  pane's 0.4 is to be tuned on the iPad between 0.35 and 0.45; what
  matters is that there is one value.
- A notebook goes back into its cover as its page, onto the cover's own
  picture of it, so it lands as the cover and nothing jumps as it is put
  down. With no cover to go into, or come out of, it shrinks as it fades
  out and grows as it fades in, from 0.86 of its size.
- A folder opens the same way, on the notebook's spring: its listing grows
  out of the card or row that was tapped to fill the listing's part of the
  window, over the listing it was in, which dims and stays where it is.
  Back puts it into that card again, and the listing under it is where it
  was scrolled to. It leaves as the card and lands as the card: the
  folder's name grows from its place in the card into the title, or back,
  drawn once, and what else is on the card goes with it, giving way to the
  listing at once, or coming in over it as it lands. One flight is one spring,
  so the first frame and the last are what is there at rest, and a tap on
  the card or on Back turns it round from where it is. What is in the folder
  is on it from the first frame, covers and all: no spinner, and only a
  cover that has yet to be drawn fades in.
  A folder chosen in the sidebar opens out of its card too, when that is in
  sight. With no card in sight to go into, or come out of, it does what a
  notebook with no cover does. A place that is not in this one, a folder
  beside it or another collection, fades in over it.
- Nothing waits long on what it opens. A notebook waits for its page
  before it flies, so it never grows into a blank sheet, but no more than
  a quarter of a second: a slower page fills in on the way.
- The more often something is used, the less it moves. Tools, colors,
  widths, undo, the Pencil's double tap and squeeze, and keyboard
  shortcuts act at once; their marks may slide in 0.18 seconds.
- A chosen tab sits on a bubble of Liquid Glass, as the system's tab bar
  draws its selection. Choosing another, the bubble's edge on that side
  leads in 0.26 seconds and the edge behind follows in 0.38 with a swing
  of 0.12, so it stretches across and draws itself in. At 0.18 it "moves
  so quick" (the maintainer, 2026-12-20).
- A floating window docks only when the person means it: carried two
  fifths of its width past the edge, where the dock's outline shows before
  the finger lifts, or flung at the edge at 2500 points a second or more.
  Any other drag or flick toward the dock only moves it.
- A thing keeps its size while it comes in. A sheet rises at its final
  width. Something that morphs lays its content out once, at the size it
  lands at, and only its frame, corners and glass travel.
- Linear only for what loops on its own, like a spinner. Ease-in only for a
  fade that must stay unseen as a flight begins.
- Motion runs at the screen's rate, 120 frames a second on ProMotion.
- Reduce Motion turns movement into a cross-fade of 0.2 seconds.
- Two exceptions. The canvas shows instantly, with no fade when switching
  tabs, because waiting for the page is the worst delay there is. And ink
  is never animated, but for paint bucket's color, which runs out from the
  tap over the area it fills in 0.3 seconds and holds nothing up.
- A strip of tape rolls off to its far end in 0.2 seconds, and back on in as
  long. It covers at once, and uncovers when the page has drawn what was
  under it.
- Judge motion as the maintainer does: record it on the iPad and step
  through it frame by frame beside Apple's version.

## Shape and size

- Corners are concentric. A control inside a container has the container's
  radius minus the inset between them. Radii come from the kit
  (`TuberNotesShared/MacaronTokens.swift`), never a one-off number. Buttons,
  capsules, popovers, dialogs and cards agree across the app.
- Every touch target is at least 44 points, even when the control is drawn
  smaller. A finger is bigger than a 28-point glyph.
- Nothing clips: a shadow, a glass edge or a selection outline is never
  cut by its parent.

## The page and the chrome

- The page scrolls under floating chrome. The chrome never reserves a band
  of the canvas: zoomed out, the page can sit under the glass.
- The keyboard never resizes the canvas. Whatever needs the keyboard
  (a text field, the Ask composer) moves above it, and the page stays put.
  The one exception is a text box on the page that the docked keyboard
  would cover, or that sits too near the top: the page lifts it to a
  comfortable height, up or down and never sideways, on the keyboard's own
  curve. A floating keyboard moves nothing.
- A docked pane keeps the page's zoom and slides the page by half its
  width beside it. A floating window sits over the page and moves nothing.
- The toolbar is made room for only while the whole page is in view.
  Zoomed in, it is glass over the page, and moving it moves nothing.

## The bar

"It works" isn't done when it looks unconsidered. Before calling interface
work finished, look at it in the simulator in light and dark, portrait and
landscape, and ask whether it would look out of place among Apple's own
apps. The maintainer's verdict on taste is final. Record the evidence and
leave the verdict.
