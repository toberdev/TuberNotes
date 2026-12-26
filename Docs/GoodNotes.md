# The GoodNotes format

What a `.goodnotes` file holds, as far as the import reads it and the export
writes it, so that people can move their notes. GoodNotes publishes no
description and none was found, so this was worked out from notebooks we
exported ourselves, of schema versions 24 and 35 (GoodNotes' own count, in
`schema.pb`), and checked against PDFs we exported of them. A backup of ours
with older notebooks in it showed more: what is marked *from the backup* was
read from how its notebooks agree with each other, with no PDF to compare
with. The older layout of a stroke was implemented clean-room. What none of
them showed is under *Not seen*.

The reader is `Modules/TNFormat/GoodNotesFile.swift` over
`GoodNotesInk.swift` and `GoodNotesCoding.swift`, and the import `Modules/TNLibrary/GoodNotesPage.swift`
and `Library+GoodNotes.swift`. The rules an import follows are in
`Docs/Contract.md`, *A GoodNotes notebook comes in as a notebook*. The other
way, the writer is `Modules/TNFormat/GoodNotesWriter.swift` and the export
`Modules/TNLibrary/GoodNotesPageExport.swift` and `Library+GoodNotesExport.swift`,
under *The library goes out as GoodNotes backs its own up*.

## The package

A zip, stored or deflated:

| Entry | Holds |
|---|---|
| `index.events.pb` | Everything that happened to the notebook and its pages, one record each |
| `index.notes.pb` | What each page's contents are kept under: 1 identity, 2 path |
| `index.attachments.pb` | The same for attachments |
| `notes/<identity>` | One page's contents |
| `attachments/<identity>` | A picture, a PDF or a recording as it came, with no extension |
| `schema.pb`, `document.info.pb`, `thumbnail.jpg`, `index.search.pb`, `search/` | Not read |

A `.pb` file and a page's contents are protobuf messages one after another,
each behind its length as a varint. Fields are named by number here. A zero
is left out, as protobuf leaves it out.

**A value that can change** is `{1: value, 2: {1: count, 2: hash}}`. When
more than one record sets it, the highest count holds.

**A length** is in 1/132 inch. A page point is 1/72 inch, so a point is
the length times 6/11. The origin is a page's top left, y down.

**A color** is `{1: red, 2: green, 3: blue, 4: alpha}`, floats from 0 to 1.

**LZ4** is Apple's framing of it: blocks that begin `bv41` or `bv4-`, and
`bv4$` at the end.

## Events

`{1: what it is about, <kind>: body}`. The kinds met:

| Kind | What happened | Read from its body |
|---|---|---|
| 30, 31 | The notebook was made, renamed | 2 name, a value that can change |
| 2 | A paper was added | 4 attachment, 5 its page from 1, 8 `{1: width, 2: height}` |
| 54 | A page was added | 3 `{1: paper}`, 4 `{1: order}` and 17 `{1: look}`, values that can change, 16 = 1 for a whiteboard |
| 55 | A page was moved | 3 its new `order`, a value that can change |
| 56 | A page was deleted | 3, a value that can change: 1 is deleted |
| 3 | A page's paper was changed (from the backup) | 3 the paper, a value that can change |
| 57 | A page was bookmarked (from the backup, and a guess from how few pages have it) | 3, a value that can change: 1 is bookmarked |
| 63 | A page was turned (from the backup) | 3 quarters of a turn clockwise, a value that can change |
| 64 | A page was named (from the backup). GoodNotes names a whiteboard's boards itself, "Board 1" on | 3 the name, a value that can change. Read for a whiteboard |
| 292 | A whiteboard's look was changed (from the backup) | 3 `{1: {2: {1: look}}}`, a value that can change, one level deeper than 54's 17 |
| 65 | An entry of an outline somebody made was put on a page (from the backup) | 2 its identity. 5 is its title and 6 the entry it is under, values that can change. Counted |
| 160, 161, 163, 210 | A recording was made, more was drawn in it, it was deleted, a line was heard in it (from the backup) | *A recording* |
| 6, 10, 33, 34, 60, 62, 102–106, 213 | An attachment, the last page looked at, covers, the language of handwriting search, a PDF's own outline, handwriting search, page contents made, that a recording was read | Nothing |

**Pages are in the byte order of their `order`,** a text that leaves room
for a page between any two others.

**A page's contents are kept under the page's identity plus one,** the
UUID taken as a 128-bit number.

**What is on a turned page is kept as it lay before the turn,** on the size
the page had then.

**A whiteboard has no size, and its paper is named and not in the file.**
See *A whiteboard's ground*.

**A paper's page is counted from the start of its PDF** (from the backup).
GoodNotes gives a PDF another identity for each hundred pages of it, with
which hundred in event 6's field 12, but every one names the same file, which
has all the pages.

## A recording

All of it from one person's backup: 142 recordings in 78 notebooks.

| Event | |
|---|---|
| 160, made | 2 the attachment that is its audio, 4 how long it is, 5 what was drawn meanwhile, 6 a value that can change, which had no value in any and is taken for its name, 10 when it began, in milliseconds since 1970, a double |
| 161, more was drawn | 3 what was drawn. What it is about is the recording |
| 210, a line was heard | 3 the recording, 4 and 5 from when to when, in seconds, doubles, 6 the language, `en` in all, 7 `{1: text}`, a value that can change |
| 163, deleted | |

**What was drawn** is `{1: {1: element, 2: {1: moment}}}`, the inner message
repeated: an element of a page and how far into the recording it was drawn.

**A length and a moment** are counted in 1/705,600,000 of a second. A moment
is more likely when a stroke was finished than when it was begun: from the
moment before to a long stroke's own is twice as long as from there to the next.
An element may have several, some from more than one recording, and the earliest
is read.

The audio is an `.m4a`, AAC in one channel. Its own length and the time it
says it was made are the event's 4 and 10, in every one looked at.

## A whiteboard's ground

GoodNotes draws dots behind a whiteboard, and neither its thumbnail nor the PDF
it exports shows them. What the file says of them was read from one person's
whiteboards, who had left the ground as GoodNotes gives it.

| | How sure |
|---|---|
| Every board's paper is `7E6CA4A6-7B89-57B5-84BF-FC9C3B4B7132`. No event 2 describes it, in any file: the GoodNotes app has it | Seen in every whiteboard, all of one person's |
| That paper is the dots | Inferred. The person says their boards are dotted, every board names it, and GoodNotes calls dots its default |
| A whiteboard's other grounds have papers of their own | Not seen. Which is which is not known |
| The rows of dots are 25 units apart (150/11, or 13.6 points), and there is one at 0 | Measured. The feet of 6,062 strokes on one board lie nearer to multiples of 25 than to those of any other step, by far: the best fit is 25.02, and starts within a quarter of a unit of 0 |
| The columns are as far apart, and there is one at 0 | Inferred, from the rows. Where strokes begin across shows no step, as writing has none that way |
| The dots' color is in 17's look | Inferred. `{2: {1: color, 2: color}}` is a gray and then white in most pages, which would be the marks and the paper. Only the second is read, and only to say that a page wasn't white |

A board's middle is at 250,000 units each way, more or less: that is where a
new board opens.

So a board that names those dots, or names no paper, comes in dotted, and one
that names another paper comes in blank and is listed. Either way the board
keeps the 25 units and where 0 came to lie, so what was written on a row is
still on it, and so it is with another ground picked later. A board scaled
down to fit has its 25 units scaled with it.

## A page's contents

Pairs of messages. The first says what the element is: 1 its identity, 3 =
1 when it was deleted. The second has one field, whose number is the kind.

**Order.** Each kind has a depth, `{1: {1: place, 3: within, 2: hash}}`:
bottom to top by place, then within, then hash. A stroke written on a shape
or a sticky note names it in field 100, `{1: identity}`; its points are
from that element's corner, it lies right above it, and it goes when that
element is deleted.

### 7, a stroke

| Field | |
|---|---|
| 2 | The points, LZ4 |
| 3 | 1 for a line whose width changes, 5 for a pencil's |
| 4 | Color |
| 5 | 1 for the highlighter |
| 6 | `{1: x, 2: y}`, how far it was moved |
| 7 | Depth |
| 9 | A held shape, when field 2 has no points |
| 20 | Has a field 1 for tape, and is empty for a pen |

The points are in the layout of the `tpl` library: `tpl\0`, the length of
the whole as a 32-bit number, the text `vuA(v)A(S(uu))A(S(uuuu))vA(f)\0`,
then, little-endian, a 16-bit version; the width as a float; and arrays,
each behind a 32-bit count: steps of 16 bits, points of two floats, curves
of four. A step of 0 begins a line at the next point. A step of 1 goes on
by the next curve, a quadratic: its control, then its end. A stroke with
part of it erased has a step of 0 for each part. The last array is the
dashes, empty for a solid line: how long the line is drawn, then how long it is
left out, each a float in eight bytes, whatever the layout says. In the 234
dashed lines seen, 178 are dashes of three widths and four and 56 dots of nothing
and two, drawn with round ends, which are ours (`Docs/Pens/behavior.md`, section 10).
None is a highlighter's or of more than one width. An older layout is the same without them,
`vuA(v)A(S(uu))A(S(uuuu))`.

**A line whose width changes,** a fountain pen's or a brush's, has the
layout `vA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)`, where every `u` holds a
float. After the version come the steps, the numbers that begin lines, and
the numbers that go on with them:

| Step | Numbers |
|---|---|
| 0, begins with a round nib | x, y, radius |
| 1, goes on | the control's x, y, radius, the end's x, y, radius |
| 4, begins with a flat nib | x, y, radius, angle |
| 5, goes on | as 1, then the control's angle, the end's angle, flatness |

A flat nib is an ellipse, `radius` long either way and `flatness` of that
thick, turned `angle` radians clockwise from upright. The line is what it
sweeps. The arrays after these are the same line as an outline, and are not
read. The three pens are told apart by nothing else.

A line can be of both kinds (from the backup). Its layout is
`vuA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)`: a width comes after the version,
−1 when no part has one, and the steps are:

| Step | Numbers |
|---|---|
| 0, begins at the one width | x, y |
| 1, goes on | the control's x, y, the end's x, y |
| 2, begins with a round nib | x, y, radius |
| 3, goes on | the control's x, y, the end's x, y, the control's radius, the end's |

**Tape** is such a line with an upright nib a tenth as thick as it is long.

**A pencil's line** has the layout
`vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))A(S(uu))A(v)A(S(uu))A(S(uuuu))A(u)`: the
width, the steps, a point for each 0 (x, y, three numbers) and a curve for
each 1 (a number that says nothing, then the control and the end, each x, y
and three numbers). The three are not read. GoodNotes draws its grain over a
third more than the width.

So a stroke is the line GoodNotes drew. What the Pencil reported, its times
and pressure among it, is not in the file.

A shape that was drawn and held is in field 9 instead: `{1: {1: point,
repeated}}` for straight lines, `{2: {1: start, 2: control, 3: end}}` for a
curve, `{4: {1: centre, 2: {1, 2: radii}, 3: angle}}` for an ellipse, turned
that many radians clockwise. `{3: {1: corner, 2: size}}` is a rectangle (from
the backup).

### 9, what fills a held shape

From the backup. An element of its own under the line round it: 3 the depth,
4 the shape as a stroke's field 9 has it, 7 the color.

### 8, an older text box

From the backup. 2 `{1: corner, 2: size}`, 5 the depth, 6 its words as RTF,
whose sizes are lengths, 7 the color behind it, 10 the room round the words.

### 1, a picture

2 `{1: corner, 2: size}` what it covers, 3 `{1: centre, 2: size, 3: angle}`
the picture itself, turned that many radians clockwise about its centre, 4
the attachment, 5 the depth. The attachment is stretched to field 3's size.
A cropped picture is an attachment of its own, already cut; the whole one
stays in the file and nothing names it.

### 21, a shape or a text box

7 the depth, 9 = 1 for a text box, 20 `{1: corner, 3: scale}`, 21 `{2:
size}` or, in the backup, `{1: size}`, 22 the outline, 30 the fill, 31 `{1: border width, 3: {1: color}}`,
32 text. The outline is `{1: {1: radius}}` for a rectangle, `{2: {}}` for an
ellipse, or `{3: {1: {1: {1: point}, repeated}}}` for a polygon, each point
from 0 to 1 across the frame.

A text box that grows with its text has 21 `{3: {1: least width, 2: most, 3:
least height, 4: most}}` in place of a size. It is as big as its text, which
32 has as 2, and the room round it, 32's 10, one number a side. One nobody
typed in has no size, and shows nothing.

### 22, an arrow

7 the depth, 31 = 1 for a head at its end, 32 `{1: width, 3: {1: color}}`,
and its route: 20 for a smooth one or 21 for one with square turns. Either
is `{1: start, 2: point, repeated, 3: end}`.

An end is `{1: point}`, or `{2: {1: {1: element}, 2: angle}}` on a shape's
border, where a line from its middle leaves it: the angle is in radians,
counterclockwise from the right, and half the border's width is added to the
frame. A smooth route passes through its points. A square one goes across
first, or down when it has 4 = 1, and turns at every line: each line between
the first and the last passes through one of its points. A turn is round by
16, or by half the shorter line beside it. A head is two lines from the end,
three widths back and three to either side.

### 20, a sticky note

7 the depth, 20 and 21 as a shape's, 30 its color, 31 text.

### Text

1 `{2: runs}`, LZ4 of `{1: run, repeated}`. A run is 1 its string, 2 its
style and 3 its paragraph, where 4 = 2 is centered. A style is 3 the color,
4 a link's address, 5 the color behind it, drawn at 0.7 of its opacity, 30
the font, 40 the size, which is a length, 50 = 1 for italic and 60 the
weight, −60 for regular and −30 for bold. −404 leaves a number to the text's
own style, 5 `{1: style}`.

## What each thing becomes

| GoodNotes | Here |
|---|---|
| A page | A page of the same size, on the paper's PDF page or picture, turned and bookmarked as it was |
| A stroke of one width | A ball pen stroke of that width, sampled along the curve |
| A stroke whose width changes | A fountain pen stroke pressed as hard at each point as draws that width; past three times its thinnest, a brush stroke, which draws to a point at both ends |
| A pencil's stroke | A ball pen stroke of its width in a lighter tone, without the grain |
| Tape | A strip of tape, lifted by a tap. One that bends is an image layer, and deleting it shows what it hid |
| The highlighter | Our highlighter, in the color that looks the same at our highlighter's opacity |
| A shape drawn and held | A stroke drawn as a held shape is |
| A picture | An image layer, turned as it was; a PDF, a PDF layer |
| A shape | Its border a ball pen stroke, its fill an image layer, its text a text box |
| A text box | A text box, its fonts by name; bold, italic, the color behind words and web and email links are kept. A link of another kind is underlined |
| An arrow | Its route and its head, two strokes drawn as held shapes are |
| A sticky note | A sticky note of its size and color, with its words and what was written on it. On a whiteboard its words are a PDF clipping lying on it, since nothing is typed on a board yet |
| A whiteboard | A whiteboard, the middle of what is on each board at ours, on its ground (*A whiteboard's ground*) and under the name somebody gave it. Its words are PDF clippings, since nothing is typed on a board yet |
| A recording | A recording of the notebook or the whiteboard: its audio as it is, when it began, its name, and its words with their times and their language |
| A whiteboard among pages | One page round everything on it, scaled down to fit the largest page |

Our pens draw from samples and GoodNotes keeps curves, so an imported line
is not the same line to the last bit: it stays within an eighth of a point
of GoodNotes', and the outside of a corner within a quarter
(`TNTests/GoodNotesImportTests`).

**When a stroke was drawn** is known only for one drawn while recording, and
then the stroke has that time, which is its place in the audio. A stroke's time is also its place in the page's order here, and the
order comes first: a stroke that was sent to the front or the back since gets a
time among those round it. As many as can keep theirs do, and of strokes from
one moment each is a millisecond later than the one beneath it. What has no time of
its own and lies beneath a stroke drawn in a recording is put before that
recording began, where the order lets it be, and what lies over them all just
before the import. How fast a stroke was drawn isn't kept, only when.

Not brought over: the handwriting search index, a whiteboard's color, a sticky note's author, an arrow's hold on a
shape, and an outline somebody made, since ours is a PDF's own. A PDF's own
outline comes in with the PDF.

## What the import says is different

The import counts these for each notebook, with the first page each is on, and
the list in Settings says them (`TuberNotesApp/ImportDifferencesPage.swift`).

| Kind | Counted |
|---|---|
| `lines`, `pictures`, `text`, `things` | An element that couldn't be read, by its kind; `things` is one of a kind not listed here, and what is outside the largest page |
| `papers` | A page whose paper is named and isn't in the file, or doesn't read |
| `recordings` | A recording whose audio isn't in the file or is no `.m4a`, or that doesn't say when it began or how long it is. One that was deleted is not counted |
| `outline` | An entry of an outline somebody made |
| `changes` | A page with an event of a kind not listed here |
| `grounds`, `colors` | A board on a paper not known, and one whose color isn't white |
| `sizes` | A board scaled down to fit, or a whiteboard's page among others |
| `dashes`, `pencil` | A dashed line in a notebook an import brought in before there were dashed lines here, which is solid, and a pencil's, without its grain |
| `links` | A link to somewhere in GoodNotes |
| `unaligned` | A board from before boards kept their grid whose ground was left as it is: its writing was all turned or resized since, or the whiteboard is open to read only |

Not counted, because every notebook would be on the list and nobody would see it: that a
curve is sampled, the highlighter's opacity, a fountain pen's stroke that comes in as a
brush's, tape that bends, a sticky note's author, an arrow's hold, and
handwriting search.

## A backup

GoodNotes' backup of everything is a zip too, of stored files: a
`.goodnotes` file for each notebook, in folders as GoodNotes has them, and
`.goodnotesmeta`, which is JSON:

    {"compatibilityVersion": 1, "items": [{"path": "A/B", "color": "blue", "symbol": "none"}]}

One item for each folder, its path without a slash at either end. A color is
a name or `#` and six hexadecimal digits; `blue` with `none` is a folder
nobody chose a look for. One over 4 GB has not been seen; the reader takes
zip's 64-bit fields. The reader is `Modules/TNFormat/GoodNotesBackup.swift`.

## What each of ours becomes

| Here | GoodNotes |
|---|---|
| A page | A page of the same size, bookmarked and in its place |
| A turned page | A turned page, what is on it kept as it lay before. One with typed text or a link on it is a page of the shape it has now, since ours stay upright on a turned page and GoodNotes turns all of it |
| A PDF page as paper | The same PDF page |
| A paper of ours, or a picture as paper | A PDF page of it, and a template's lines as lines |
| A pen's stroke | A stroke in its color as a light page shows it, of one width or of the widths our engine drew. A dashed line of one width goes as GoodNotes' own dashes, and one whose width changes as a line for each dash. A held shape too: its line, not a shape to pull at |
| The highlighter | The highlighter, at our highlighter's opacity |
| A fill | A picture of it, beneath the lines round it: a page of a PDF, so its edge stays sharp. The one fill GoodNotes is known to keep is a drawn and held shape's (kind 9), and none was seen with an outline of many points, or with a hole |
| A stroke with part erased | A stroke for each part that is left |
| Tape | A picture of the strip, a page of a PDF. Deleting it shows what it hid |
| A sticky note | A picture of its paper, a page of a PDF, with its words a text box and its writing strokes. A folded one goes open. One that is typed on and turned or scaled is one picture, words and all |
| A shape | A picture of it, a page of a PDF, with its words a text box. One turned or scaled is one picture, words and all |
| An arrow | A picture of it, words and all, a page of a PDF. It doesn't follow a shape there |
| A picture | A picture, turned as it was: a JPEG, or a PNG when it can be seen through. A cropped one goes already cut |
| A PDF clipping | A picture whose attachment is that one page |
| A slanted or mirrored picture | A page of a PDF with it drawn as it lies |
| Typed text | An older text box, as RTF: its fonts, sizes, bold, italic, underline, colors, the color behind words and its links. A size is to the nearest quarter of a point, which is as fine as RTF's are. Our system's own faces go as Helvetica Neue, Georgia, Avenir Next and Menlo. A list's marks and a title's size are written out |
| A link to a page | Its words, "Page 4", with no link |
| Front, back and the ink between | The same order |
| A page lying on a whiteboard | A picture of its paper, a page of a PDF, with what is on it over that as itself |
| A whiteboard's board | A page of a whiteboard, the board's middle at 250,000 units across and down, and then moved by less than a step, so that one of its marks lies on one of GoodNotes'. All of them do on a board that came from there and wasn't scaled down; the marks of a board made here are 18 points apart, so they don't |
| A folder | A folder in the nearest color and symbol |

Not brought over: recordings, the assistant's notes, side tabs, tags, a board's name, a
bookmark's title, when a stroke was written and how hard, and what is
in the trash. A board's ground goes as a paper GoodNotes has only for the dots.
For a grid and a blank one the file names an identity of our own, which our
import knows; what GoodNotes shows for a paper it hasn't got is not known.

## What a file of ours says

The export writes what the import reads and, beside it, every field that
GoodNotes' own files always had, whether or not its meaning is known. Its
entries come in another order, contents first, because a page is written as
soon as it is read. These are the fields the import has no use for.

- Every event says when it happened (a double, in milliseconds), an identity
  of its own, which device it happened on, a number of that device's own, and
  a clock that only goes up. The four are fields 10, 11, 13 and 14, or 10, 11,
  14 and 15 in event 6 and 10, 11, 15 and 16 in event 2. After them comes the
  schema version the event needs: 24 here, and 31 for a whiteboard's.
- 30, the notebook made: 1 its identity, 3 and 7 the papers of a new page and of the
  cover, 6 = "P", 9 the language, 15 = 4 for a whiteboard, 17 to 19 empty. The
  cover's is an identity the GoodNotes app has written in it.
- 6, an attachment: 1 its identity, 2 the file's, 5 its bytes, 6 the notebook,
  12 `{1: first page, 2: pages}` for a PDF that is paper and empty for a picture.
- 2, a paper: 1 the notebook, 2 its own identity; 12, 13, 17 and 19 empty.
- 54, 57 and 63: 1 the notebook, 2 the page. What 63 has beside its value was
  not looked at: it is written as 57 is.
- 10, the last page looked at: 1 the notebook, 2 the page.
- 102, a page's contents made, for a page with something on it: 1 the
  contents' identity, 16 the notebook.
- An element's first message: 2 the count and hash of its last change, 4 the
  attachment of a picture, 8 the device, 9 a count of changes, 14 = 5381, 16
  the version.
- A stroke: 6, 9 and 20 empty, 15 the same count and hash, 21 the version. A
  picture has them in 15 and 18, and a text box in 15 and 27, with 4, 9, 18, 19
  and 21 as an untouched one of GoodNotes' has them.
- `schema.pb` is `{1: version}`, and `document.info.pb` is empty, or `{1: 4}`
  for a whiteboard. `index.search.pb` is empty, for GoodNotes to fill in.
- **A line whose width changes** also has its outline, in the arrays after its
  curves: for each curve a number and that many steps, 0 to go to a point and 2
  for a cubic to one, then the points and the cubics' numbers. What the number
  for each curve counts is a guess: here, its steps. GoodNotes also uses arcs,
  which these don't.

## Not seen

Neither the four notebooks nor the backup had these, or not in a way that says
what they are, so nothing here says how they are kept:

- an event of a kind not listed here. One about a page is noticed, and the
  import says that page may differ. The backup had one, 292, which seems to
  be about a page's color;
- a whiteboard on any ground but the one a new one has, and whether that one's
  columns are where its rows say;
- whiteboards and pages in one notebook;
- tape with a pattern, or shown see-through;
- an arrow without a head, with one at its start, or with words on it;
- a weight of text other than regular and bold, and underlined or struck
  text;
- one kind of shape in the backup, an element of kind 21 with fields 1 and 2
  the others don't have. It is left out, and the import says so.
