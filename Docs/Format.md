# The format

What a TuberNotes library is on disk and on the wire. The Rust core,
`crates/tubercore/src/log/`, is the one implementation; every platform links
it. Where this file and that code differ, the code is wrong.

Status: the log, the merge, packs and the SQLite space are built and
tested in Rust (`cargo test`), with a Swift face, `TNFormat`'s
`Space.swift`. The app saves through it: `SpaceStore` holds the one space
a library is, every notebook's `NotebookStore` and the library's
`LibraryStore` reach it through that actor, and the package format before
it is gone. Packs travel through a folder in the person's own storage, for
backup and sync (`Docs/Cloud.md`), and a notebook goes out whole in a file of
its own, a `.spud`. Sharing one that stays joined, a notebook's own encryption
and purge are designed here, not built.

## Why it is a log

Every edit is a **patch** from one **writer**: this iPad, a Mac, an MCP
server, a collaborator. A notebook is not a file that is rewritten; it is
what its patches add up to. Two devices that hold the same patches show
the same notebook, whatever order the patches arrived in, with no server
deciding. That one property is what makes sync through any folder, a home
server, or live collaboration the same problem.

## Objects and fields

Everything is an **object** with a 16-byte identity, minted once by the
writer that makes it and never reused. An object is a set of **fields**,
each a name and a value of bytes, or absent. A patch is a list of **sets**:
object, field, value. That is the only operation there is.

A field holds the value of the set with the greatest **stamp**: last
writer wins, per field. A stamp is the patch's Lamport clock, then its
writer, then the set's place in the patch, compared in that order. A
writer's clock is one more than the greatest it has seen, so a set made
after seeing another always wins over it, and two made without seeing each
other are ordered the same way everywhere. An exact tie, which only two
devices running as one writer can make, goes to the greater value.
Merging is that comparison and nothing else, which is why it converges.

Three field names are the core's own:

- `kind`: what the object is, as UTF-8 (`page`, `stroke`, ...). An object
  with no kind does not exist.
- `place`: the parent's identity, then a **position**, bytes compared as
  unsigned. Siblings are listed by position, then by birth. A position
  between two others is always mintable (*Positions*). An object is never
  its own parent, and a position never ends in a zero byte.
- `alive`: one byte. `0` hides the object and everything under it; absent
  or `1` shows it. Deleting is setting it to `0`, undoing a delete is
  setting it to `1`. Nothing is removed from the log.

An object's **birth** is the least stamp of any set on it, so it does not
depend on arrival order either.

Every other field is the app's, and its value is opaque to the merge. The
app writes JSON for small records (sorted keys, so the bytes are the same
for the same value) and the ink engine's own encoding for strokes.

## What the app's objects are

| Kind | Parent | Fields |
|---|---|---|
| `notebook` | none; its identity is its `NotebookID` | `created`: seconds since 2001 as a little-endian double's bits; `appearance`: `light` or `dark`, UTF-8, when the notebook draws its pages one way whatever the app's setting, absent when it follows the setting |
| `page` | its notebook, by position | `page`: its record, `id`, size and paper, as JSON, with `rotation` when it has been rotated, the paper with a key for each thing about it that is not the kind's default (*A drawn paper*); `bookmark`: the mark's title, UTF-8, when marked; `inked`: `[1]` once ink was ever saved; `trashed`: when the page was moved to the notebook's trash and the page it followed, as JSON, while it is there; `tag/` and a tag's identity in lower case, one field for each tag it has: `name` and `color`, what the tag was called as it was put on, as JSON, read only where the library has no such tag; `task/` and a task's identity in lower case, one field for each task on it: which strokes are its words, each identity's 16 bytes one after another; `due/` and the same identity: the day it is due, as `2026-12-24`, when it has one |
| `layer` | its page, its ply or its board, by position | `layer`: the layer as JSON, with `raised` when it is above any of the ink, and a text's `mode`, `paragraphs`, `spacing` and `hugs` where they are not the default, a photo's `crop` when it has one, a sticky note's `text` and `folded` when it has words and when it is folded, and the keys of a shape and an arrow that are left out below |
| `ply` | its page, by position from the lowest | `name`, UTF-8; `hidden`, `[1]` while it is; `locked`, `[1]` while it is; `seen-through`, one byte, 1 to 90 in a hundred, when it is |
| `whiteboard` | none; its identity is its `NotebookID` | `created` and, when it has one of its own, `appearance`, as a notebook's |
| `board` | its whiteboard, by position | `board`: its record as JSON, `id` and its ground, which is written as a drawn paper is, `"paper": {"kind": "dotted"}`, and is `blank`, `dotted` or `grid`, with `spacing`, the points between its marks, and `origin`, the `x` and `y` of one of them, less than a step from the board's middle, both when they are not where every board has them (18 points, from the middle) and neither otherwise; `name`: what it is called, UTF-8, when it has been named; `tag/`, `task/` and `due/` fields, as a page's, the strokes of a task on any of its tiles |
| `tile` | its board, by birth; its identity is derived from the board and the cell | `tile`: its cell as JSON, `column` and `row`, each -64 to 63 |
| `row` | its table's layer, by position | `row`: its `height`, and its `color` when it has one, as JSON |
| `column` | its table's layer, by position | `column`: its `width`, its `alignment` when that isn't `leading`, and its `color` when it has one, as JSON |
| `cell` | its row, by birth; its identity is derived from the row and the column | `cell`: its `column`, as JSON; `words`: what is typed in it as JSON, `runs` and `paragraphs` as a text layer has them, when anything is |
| `stroke` | its page, its ply, its tile, the sticky note or the cell it was written on, or the `aside` beside its page, read by the time in its record and then by birth | `stroke`: the record; `transform` |
| `aside` | its page or its board; its identity is that one's with the sixteen bytes `notes beside one` laid over it, by exclusive or, so two iPads that write beside one page while apart write in one | none: it is what the strokes of My notes are under, made with the first of them |
| `erase` | its stroke, by birth | `area`: one area the standard eraser took; or `cut`: one the precision eraser cut along its outline; never both |
| `recording` | its notebook or its whiteboard, by birth | `recording`: its record as JSON, `audio`, the asset that holds it, and `stretches`, each a `start` in milliseconds since 1970 and a `length` in milliseconds; `name`, UTF-8, when it has been named; `transcript`: its words as JSON, once read, `language`, a BCP 47 tag, and `lines`, each with its `start` and `end` in the audio, in milliseconds, and its `text` |
| `deck` | its notebook or its whiteboard; its identity is that one's with the sixteen bytes `flashcards of it` laid over it, by exclusive or | none: it is what its cards are under |
| `card` | its deck; its identity is its `CardID` | `card`: its record as JSON, `cardID`, `made` in milliseconds since 1970, `page`, the page or board it is from, when there is one, `taped`, `true` and only written then, and `question` and `answer`, each side's layers' identities from the back to the front; `paused`, one byte, 1, while it is; and an element's `ink`, `layer/<LayerID>` and `ink/<LayerID>` for each side, under `question/` and `answer/` |
| `review` | its card | `review`: one answer as JSON, `at` in milliseconds since 1970, `day`, the date where it was given as days since 1970, and `answer`, `again`, `hard`, `good` or `easy` |
| `tab` | its notebook, by birth | `name`: what the side tab is called, UTF-8, never empty; `color`: one of `blue`, `yellow`, `green`, `red`, `purple` and `gray`, UTF-8, any other name drawn gray and kept; `at`: the identity of the page it stands at, 16 bytes |
| `tag` | the space root; its identity is made from the word it was first made as: FNV-1a, 128 bits, over `tubernotes tag/`, the word folded for case and width, `/` and which one of that word it is, from 0, as a version 8 UUID | `name`: what the tag is called, UTF-8, never empty; `color`, as a `tab`'s |
| `folder` | a folder or the space root; its identity is its `FolderID` | `name`; `folder`: its record, `formatVersion`, `folderID`, `color`, one of eight names, and `symbol`, any name, drawn as a folder where it is not known, as JSON; `created`; `starred`; `trashed` |
| `entry` | a folder or the space root | `name`; `notebook`: the identity it names; `starred`; `locked`; `trashed` |
| `template` | the space root; its identity is its `TemplateID` | `name`, UTF-8; `template`: its record as JSON, `templateID`, its `paper`, always a drawn one, and with artwork the `width` and `height` of the page that was drawn for |
| `element` | the space root; its identity is its `ElementID` | `name`, UTF-8; `element`: its record as JSON, `elementID`, and `layers`, their identities from the back to the front; `ink`: its loose strokes as an ink archive, when it has any; `layer/<LayerID>`: one of its layers, as a `layer` object's record is; `ink/<LayerID>`: what is written on that sticky note, as an ink archive; `tasks`: the tasks among its strokes as JSON, each its `id`, its `words` and its `due` day, when it has any |
| `settings` | nowhere: one object of a fixed identity, in the space root's scope | one field per preference a sync shares, under the preference's key, as JSON |

An element's ink and layers are in its own fields and not objects of their own,
since it is saved whole and never changed: a rename and a move are all that is
done to it. Its drawing begins at the origin. A table's rows and columns
are in its own record there, with their identities and their cells' words, and
`ink/` and a cell's identity is what is written in it. A stroke on a sticky note is in
the note's own points, as it is on a page, and an arrow names shapes of the
same element or none.

A task is writing on a page, and two strokes of its own beside it. Its identity is
FNV-1a, 128 bits, over `tubernotes task` and its words' identities, 16 bytes each
in the order of their names, as a version 8 UUID, taken as the task is made and
kept when a word is lost. The circle's identity is the same sum over `tubernotes
task circle` and the task's, and the check's over `tubernotes task check` and the
task's. Each is a fill of fixed points, 16 across about its own origin, the circle
two rings and the check a disc and a tick, put in its place by its transform. Its
time is the last word's as the task was made. A task is there while its field, its
circle and a word of it are; it is done while its check is there too, and a check
with no task under it is not read. A field that does not read is passed over and
kept as it is.

A folder's or an entry's `trashed` is the item's trash record as JSON: `formatVersion`, the path of
the folder it sat in, its name, and when it was trashed. `starred` is
`[1]`, and so is `locked`, which hides the notebook in the app and changes
nothing about how it is kept; any value there is a lock. Folders and entries sit at the empty position: a listing sorts by
name, so their order is not the log's to keep.

A stroke's record is set once and never changed: identity, pen, brush
version, when it was put on the page, every sample. What changes is its `transform`,
from a lasso move, and its mask, which is its live `erase` children. A
standard or precision eraser pass adds an `erase` child whose identity
is derived from the stroke and the area, so the same area written twice
is one child; a cut's identity is derived under a label of its own, so a
cut and an area along the same sweep are two. Both fields hold the same
bytes, a radius and the places the eraser passed, or for the standard
eraser's bite past its circle the places along the stretch of line it
took, at a radius of 1/1024 point: the field says what was
done to the ink there. A straightened highlight's record holds its first
and last samples only, and a stroke a hold made a shape holds the shape's
own points as its samples, a second apart, at the force the hand drew
with. Undo sets `alive` back; nothing is rewritten.

The brush's kind is 0 for the fountain pen, 1 the ball pen, 2 the brush, 3
the highlighter and 4 a fill, which is an area painted one color and no
line. A fill's samples are its outline: rings of three points or more, each
closed from its last point to its first, a sample's time being the number of
its ring, from 0 with none left out. Force and angles are 0, the brush's
width is 1 micrometre and its settings are 0, and a record that says
otherwise is refused. A place is inside when it is inside an odd number of
the rings. What an area or a cut takes from a fill is the same: whatever lies
within the radius of its path.

A brush's line is 0 when it is solid, 1 when it is dashed and 2 when it is
dotted (`Pens/behavior.md`, section 10), and is 0 for a fill. It is written in
the number that holds the brush's version, above its lowest eight bits, so a
solid line's bytes are what they were before there were others, and a build that
has only solid lines refuses a dashed one as a newer brush's.

`rotation` is 90, 180 or 270, the degrees clockwise a page has been rotated
from the way its paper lies upright. The size in the record is the page's
as it is shown, and ink and layers are where they are shown; only paper is
drawn through `rotation`. A page in the trash has `alive` at `0` like any
deleted object, with its layers and strokes as they were: `trashed` is what
tells it from a page that is only deleted, and restoring sets `alive` back
and clears it.

A text layer is its `rect`, its `runs` and its `alignment`, and four keys
that are each absent when they say what their absence says, so a text from
before them is the bytes it was. `mode` is `page` for the page's own column
and `markdown` for text whose runs hold Markdown as it was typed; absent, it
is text placed where it was tapped. `paragraphs` is one name for each
paragraph: `body`, `title`, `heading`, `small`, `bullet`, `todo`, `done` or
`quote`; absent, all are `body`, and Markdown never has it. `spacing` is the
paper's line spacing the text was begun on, of which every line is a whole
number tall. `hugs` is `true` while the rect follows the words' width. A
run's `font` is `system`, `serif`, `rounded`, `mono`, or `family:` and a font
family's name. Its `highlight`, the color behind the words, written as
`color` is, and its `link`, an `http`, `https` or `mailto` address, are each
absent from a run that has none.

A photo's layer keeps the whole photo's `asset` and `naturalSize` whatever is
seen of it. Its `crop` is the part that is seen: `x`, `y`, `width` and `height`
in the photo's own pixels, whole numbers inside it, and `turns`, 0 to 3 quarter
turns clockwise. The layer's transform takes the unit square to that part as it
is turned. All of the photo without a turn is written as no `crop`, and one
written out is refused.

A strip of tape is a layer whose `tape` is its `color`, written as a run's is
and never see-through, and whose transform takes the unit square to what it
covers. Whether it is lifted is written nowhere.

A sticky note is a layer whose `sticky` is its `size`, two numbers in points of
its own, 44 to 4,096 each, and its `color`, written as a tape's; `text`, a
text layer's keys in those points, when anything is typed on it; and `folded`,
`true` when it is folded up and absent when it is open. Its transform takes the
unit square to the open paper, folded or not. It always has `raised`.

A shape is a layer whose `shape` is its `size`, two numbers in points of its
own, 20 to 8,192 each, its `form`, one of `rounded`, `rectangle`, `oval`,
`diamond`, `triangle`, `parallelogram`, `hexagon` and `star`, and its `border`,
written as a tape's color; `fill`, another, when it isn't seen through; `line`,
`dashed` or `dotted`, when the border isn't solid; and `text`, a text layer's
keys in those points, when it has words. Its transform takes the unit square to
the box round it. Nothing is filed under one.

An arrow is a layer with no transform whose `arrow` is its two ends, `from` and
`to`, and its `color`; `route`, `curved` or `stepped`, when it isn't straight;
`heads`, 2, when it has one at `from` too; `line` as a shape's; `scale`, how
much larger than its own points its line, its heads and its words are drawn,
when that isn't 1; and `text`, when it has words, its rect about the middle of
the arrow. An end is `at`, a point of the page or the board, and, when it is on
a shape, all three of `layer`, the shape's identity, `side`, `top`, `right`,
`bottom` or `left` as the shape is turned, and `way`, the way out of the shape
there in degrees clockwise from the right. `at` and `way` are where the side was
when the arrow was last saved, so an arrow is drawn from its own record; a shape
that is moved is saved with every arrow on it, in one patch. How the arrow goes
between its ends is written nowhere. A key that says what leaving it out says is
refused.

A page lying on a board is a layer whose `leaf` is its `size`, two numbers in
points, the page's width and height as its paper lies upright, each within what
a page may be; and its `paper`, a page record's, always a drawn one, so one that
was a photo or a PDF page is `blank` with that for its `artwork`, `colors` kept.
Its transform takes the unit square to where the sheet lies, turned as the page
was. What was on the page is not in it and nothing is filed under it: that is
layers and strokes of the board's own.

A table is a layer whose `table` is one key, `header`, `true` when its first row
is a header and absent when it isn't. Its transform takes the table's own
points, from its top left corner, to the page, and not a unit square, so that
adding a row changes nothing of it. It always has `raised`. Its columns are 24
to 4,096 points wide and its rows 24 to 8,192 tall. A cell is made with the
first thing that is put in it. Its identity is the first 16 bytes of SHA-256 of
`TuberNotes cell`, the row's 16 bytes and the column's, so that two devices make
one object for one cell. A cell whose column is dead, or is no column of its
table, is not there, and neither is a table with no row or no column.

A stroke written in a cell is filed under it, and its `transform` puts it in the
cell's points, from the cell's top left corner. Where it is on the page is that,
then the widths of the columns before it and the heights of the rows above, then
the table's transform.

A stroke written on a note is filed under it, on a page and on a board, and its
`transform` puts it on the paper, in the note's points. Where it is on the page
is that and then the note's own transform from those points, so a note is moved
with what is on it by one set. Its place among the page's strokes is the
note's. A stroke that comes to lie on a note or leaves one changes its
`transform` and its `place` together, as one that changes tile does.

A page nobody gave a second layer, as a person calls them, has no `ply` under
it. One that has them has a `ply` for each, and one of them can be the page's
own, whose identity is the first 16 bytes of SHA-256 of `TuberNotes ply` and the
page's 16 bytes: the layers and strokes of that one are the page's children, as
they were before there was another, and nothing is under its object. Those of any
other are its children. The page's own is made with the first other, in one
patch, and one that finds none has it lowest, called `Layer 1`. Deleting a ply
sets `alive` to 0 on it and on each layer and stroke that is on it. One that is
dead with something living on it, which another device put there meanwhile, is
read as living; the page's own is, when the page has any living layer or stroke
of its own. A page whose plies are all dead has its own, with nothing on it.
What is moved to another ply goes there as a paste goes on a page: a layer keeps
its identity and changes its `place`, and a stroke is a new one, as one brought to
the front is, since its record holds its time. The page's `task/` and `due/`
fields are for its tasks on every ply. Which ply is written on is written nowhere.

A page's layers and strokes are drawn in one order. A layer with no
`raised` is beneath all the ink, in the layers' positions. `raised` is
milliseconds since 1970, the clock a stroke's record keeps its time in,
and puts the layer above every stroke older than it and beneath every
other. A stroke is moved in the order as a new stroke with another time,
since its record holds the one it has.

The kind of a document's root object, `notebook` or `whiteboard`, is the
one thing that says which it is.

A board's ink is filed in tiles, squares 1,024 points on an edge counted
from the board's middle: the cell right of the middle and below it is 0, 0.
A stroke is under the tile its first sample is in, with its transform
applied. A cell has its top and left edges, and the last column and row
have the board's far edges, at 65,536 points, too. A tile's identity is the
first 16 bytes of SHA-256 of `TuberNotes tile`, the board's 16 bytes, and
the column and the row, each a little-endian 32-bit integer. So two devices
that write in one empty cell make one tile, and the merge puts both their
strokes in it. Setting its kind, place and cell twice sets the same values.

A tile is made with its first stroke and is never deleted. One whose cell
does not read, or is not the one its identity comes from, is refused alone,
and so is one whose ink does not read. A move that takes a stroke's first
sample into another cell sets the stroke's `transform` and its `place`,
under the other tile. The merge keeps each of the two by its own stamp, so
two devices that move one stroke at once can leave it under a tile that is
not its home. That is not damage: a reader draws a stroke wherever it is
filed, and a writer that changes it files it under its home.

A recording is made in one or more stretches, each recorded without a pause,
and its audio is the stretches end to end with nothing between them. So the
audio is as long as its stretches together, a place in it is the moment
`start` plus how far into the stretch it is, and that is the clock a
stroke's record keeps its time in. The record is set once. A transcript is
replaced whole when the recording is read again. One with no lines is a
recording with no speech in it, and no `transcript` is one that has not been
read. Deleting a recording sets `alive` to `0`, clears `name` and
`transcript`, and deletes the audio's file; the record stays, and names the
file for every other device to delete.

The notebook and its library entry are two objects on purpose: where a
notebook sits, what it is called, whether it is starred, locked or trashed, is
the owner's library; its pages are the notebook, and are what is shared.
A notebook's own title, for a share to carry, is designed, not built.

Where the current page is, and anything else that is one device's alone,
is in the store's local table, under `view/<NotebookID>`, and never in a
patch. A notebook's is `{"currentPageID": ...}`. A whiteboard's is the board
showing and the camera each board looked at was left with, the point in the
middle of the screen and the zoom: `{"board": ..., "cameras": {<BoardID>:
{"centre": {"x": 0, "y": 0}, "zoom": 1}}}`. Under `reading/<NotebookID>` is
`true` while the notebook is open to read only here, and no bytes otherwise.
Under `import/differences` is what imports brought in differently and what they
refused, until the person takes it off: `{"notebooks": [{"id": <NotebookID>,
"differences": [{"kind": "dashes", "count": 2, "page": <PageID>}]}], "refusals":
[{"id", "name", "folder", "reason"}], "looked": [<NotebookID>], "heard": [<NotebookID>]}`, where `looked`
has every notebook an import has compared, and `heard` those of them compared
since recordings come in, absent when there are none. One that does not read is as none.

The assistant's are there too, as JSON, and no more in a patch, and so is
the note of a recording being made. A value of
no bytes is none: the table takes no key out, so a deleted value is
overwritten with nothing.

| Key | Value |
|---|---|
| `recording` | the recording being made, until it is kept: its `id`, the `document` it is for, the `language` its words are read as, and `marks`, each the place in the audio a stretch begins, `at`, and when that was, `start` |
| `ask/chats` | the list of kept chats: `id`, `title`, `updated`, and `preview`, its questions' first words |
| `ask/chat/<UUID>` | one chat: its turns' questions, answers, cards, steps and places, and no picture |
| `ask/memories` | what is remembered about the person, as one list |
| `ask/pages/<NotebookID>` | the words read off the notebook's pages: `{"reader": "2...", "pages": [{"id": ..., "revision": "9f...", "saved": 1766400000000, "text": "one line\nand the next", "boxes": [72, 90, 200, 14, ...], "kinds": "ht", "words": [[72, 40, 118, 60], ...], "others": [["one lime"], []]}]}` |

In the last, `boxes` is each line's `x`, `y`, width and height in whole page
points, rounded out. `kinds` is a letter a line: `h` handwriting, `t` typed,
`p` a PDF's, `i` a picture's. `words` is where each of a line's words
starts and how wide it is, in turn, and is empty for a line that does not
say. `others` is the other ways a line may read, which a search looks at
too. `reader` is what the pages were read by, and words another reader read
are found until they are read again. `revision` is a digest of what the words were read
from, the page's ink, text boxes, pictures and paper, and a page whose digest
is another is read again. `saved` is the notebook's mark when the page was
last seen to match, so a notebook that has not changed since is not looked at;
it is absent for words read from edits not yet saved. The mark is the time of
the notebook's last patch, in milliseconds since 1970, times 2^20, plus how
many different times its patches have: a patch another device wrote earlier
moves it too, and one that is no change, which says the last one's time, does
not. A device writes each change at a later time than the notebook's last,
whatever its clock says. The key is a cache: one that does not read is made again from the
pages, and it goes with its notebook when that is deleted for good.

Assets are files beside the space, `Assets/<NotebookID>/<AssetID>.heic`,
`.pdf`, or `.m4a` for a recording's audio, AAC in one channel, written once and read mapped. A layer or a page's paper names
one by its file name. What a saved template prints is in
`Assets/Templates/`, named by the template's record, and so are the photos and
PDFs of a saved element, named by its layers: they are of the space
root's scope, as the template and the element are, and nothing in a notebook's
directory. A page made on the template has a copy under the same name beside
its notebook's own assets, and an element put on a page a copy under a new one.

### A drawn paper

A page's record and a template's write a drawn paper the same way. `kind` is
always there, `blank`, `lined`, `grid` or `dotted`. Every other key is absent
when it would say the default:

| Key | Value | Absent |
|---|---|---|
| `spacing` | points between marks, 5 to 72 | 24 for `lined`, 18 for `grid` and `dotted`, none for `blank` |
| `weight` | a rule's thickness in points, 0.25 to 3 | 0.5 |
| `color` | `yellow`, `green`, `blue`, `dark`, or `#RRGGBBFF` | white |
| `lineColor`, `marginColor` | `#RRGGBBFF`, the day color, as ink's is | chosen to read on the paper |
| `layout` | `cornell`, `legal`, `twoColumns`, `threeColumns`, or an object | `{"margins": {"top": 72}}` for `lined`, and nothing for the others |
| `artwork` | `asset`; `sourcePageIndex` for a PDF; `colors`, `kept` | nothing printed |
| `planner` | the date a planner's page is of: `span`, `day`, `week` or `month`, and `first`, the day in the first column, as days since 1 January 1970, 0 to 84005. A month's is the last day a week begins on that is not after the 1st. Only `blank` has one, and only without a `layout` | a page of no date |

A layout's object has `margins` (`top`, `bottom`, `leading`, `trailing`, in
points, 0 to 288), `columns` and `rows` (1 to 12), `gap` in points,
`frames`, `header` and `checkboxes` (`true`), `side` (`at`, a share of the
width; `double` and `clear`, `true`), `footer`, a share of the height, and
`staff` (`lines`, and the `gap` after each group in points). What is not
there is 0, 1, false or none, and is never written. A layout that is one of
the four with a name is written as the name.

## Scopes

Each patch belongs to one **scope**: a notebook's or a whiteboard's
identity, or the space root for the library's own objects. A writer
numbers its patches from 1 in each scope, with no gaps, so a reader can
tell it holds all of a writer's patches up to some number. A space's **version** in a scope is that number
for each writer. Sharing a notebook is sending its scope and nothing
else.

## Packs

Patches travel in **packs**: one writer, one scope, a run of consecutive
patch numbers. A pack is hashed and signed once, not each patch: a
stroke is small and a signature per patch would double it.

```
"TNPK"            magic
u8                version, 1
u8                flags; bit 0: the payload is encrypted
[16]              scope
[32]              writer's Ed25519 public key
varint            first patch number
varint            patch count
varint, bytes     payload: each patch, length-prefixed
[32]              SHA-256 of everything above
[64]              Ed25519 signature of that hash
```

A writer's identity is the first 16 bytes of SHA-256 of its public key, so
nobody can write a patch under another writer's name. A pack is refused,
whole, on a bad magic, version, length, hash or signature, a patch whose
writer or scope is not the pack's, or numbers that do not run on. A patch
already held is skipped: ingesting is idempotent.

A patch:

```
u8                version, 1
[16]              scope
[16]              writer
varint            number in the scope
varint            Lamport clock
varint            wall time, ms since 1970; shown, and never compared by a merge
varint            object count, then each object [16]
varint            field-name count, then each name: varint length, UTF-8
varint            set count, then each set:
  varint            object index
  varint            field-name index
  u8                0: absent, 1: a value follows
  varint, bytes     the value
```

Varints are unsigned LEB128, at most 10 bytes, minimal. Indices are in
range, names are UTF-8 at most 64 bytes, no two objects or names in the
tables are equal. Anything else is refused, never repaired.

## The space on disk

One SQLite database per library, `Library.tnspace`, in WAL mode. Tables:

- `meta`: the schema version, which is 10, the space root's identity, the
  local writer's key. A space at 2 to 9 is stamped 10 in the transaction
  that opens it, and nothing else in it changes: 3 only adds kinds, a
  whiteboard's, 4 only adds the kinds `template` and `settings` and keys in a
  drawn paper, 5 only adds the kind `recording`, 6 only adds the fill
  among a stroke's brushes, 7 only adds `tape`, `sticky`, `shape`,
  `arrow` and `leaf` among a layer's, a photo's `crop`, a drawn paper's
  `planner`, strokes under a sticky note, the kinds `element`, `deck`, `card`,
  `review`, `tab` and `tag`, and a page's `tag/`, `task/` and `due/` fields,
  8 only adds `table` among a layer's, the kinds `row`, `column`, `cell`,
  `ply` and `aside`, strokes under a cell, and layers and strokes under a ply,
  9 only adds the `spacing` and `origin` of a board's ground, and 10 only adds
  the dashed and the dotted line among a stroke's brushes, so an earlier
  space holds none of them. Any other version is refused, and the space left as
  it was.
- `writers`: every writer seen, and its public key.
- `patches`: every patch, by scope, writer and number, with its body as
  written. This is the truth; everything else is derived from it.
- `fields`: for each object and field, the winning stamp and value.
- `objects`: for each object, its kind, parent, position, alive, scope
  and birth, indexed by parent, so a page's strokes are one range read.
- `blobs`: bytes by identity, written once; built, and unused by the app,
  whose assets are files.
- `packs`: the signature of every pack held, by its range, so a pack can be
  put together again byte for byte. A pack that covers others replaces them.
- `local`: this device's own values.

A save is one transaction: the patch, and the fields and objects it wins.
A crash leaves the store at the last committed save, which SQLite
guarantees, and nothing is half written for a reader to find.
`fields` and `objects` can be rebuilt from `patches` alone, and a test
proves that rebuilding gives the same tables.

The local writer's secret key is in `meta`, protected by the iPad's data
protection like the rest of the file. A device backup carries it with the
library it signs, so a restored iPad would be the same writer twice. What
prevents that is a mark: sixteen random bytes in `local`, under `device`,
and in the Keychain for this device only. When they differ, the space gets
a new writer before a pack leaves the device. The patches the old writer
had sealed stay its own; those it had not are written again as the new
one's, clock and time kept.

## A notebook in a file

A `.spud` is one notebook or whiteboard, whole and still editable, to keep
anywhere, hand to somebody and open again. Its type is `com.tubernotes.spud`.
It is a zip, every entry stored and none packed, so what is in a file is never
more than the file, and it holds these and nothing else:

| Entry | What it is |
|---|---|
| `manifest.json` | what the file is, as JSON |
| `packs/1.tnpk`, `packs/2.tnpk`, ... | the document's patches, as packs, from its first with none left out |
| `assets/<AssetID>.heic`, `.pdf`, `.m4a` | every asset something in the document names, a recording's audio among them |

```json
{ "document": "UUID", "formatVersion": 10, "kind": "notebook", "name": "Biology" }
```

`formatVersion` is the schema version of the space that wrote the file. It is
read first, before another entry is looked at, so the manifest keeps its name,
its place in a stored entry and this key in every version to come; a greater
one than the reader's own is refused by its number. The first was 5. `kind` is
the kind of the document's root object, `document` the scope the packs are of,
and `name` what a library that opens the file calls it.

The packs are not the document's own. It is written again, as it is now, into
a space in memory, the document and every page, board, layer, stroke and
recording under a new identity, by the writer that space was made with, and
that is sealed. So the file has no history: no patch from before it, no dead
object, no page from the trash, no recording that was deleted, and no asset
only one of those named. A recording still being made is no part of the
document yet and is not in it. The signature says that the packs are as they were
written and not who wrote them: the writer is nobody's.

One thing somebody rubbed out does go: a stroke erased in part is its whole
record and its mask, here as everywhere, since the engine draws what is left
from both. A stroke with nothing left is dead, and is not in the file.

A reader takes nothing in it on trust. It opens the file into a space in
memory too, and refuses it all for an entry it does not know, one named twice
or by a name an asset is not written under, a checksum, a hash or a signature
that is wrong, an asset missing or that nothing names, one over 256 MB, packs
over 512 MB together, or a page, layer, tile or recording that does not read.
Then it writes the document into the library as a duplicate is written, under
new identities again. No patch from a file enters a library's log, so nothing
in one, its clocks included, can reach what is there.

## Positions

A position is bytes. Between two positions `a < b` there is always one
more, `between(a, b)`: the first byte where they differ is split, or a
byte is appended. The empty position sorts first, and lists by birth:
strokes and erase areas use it. Past the last position the next is the
closest one, so appending, the common case, grows a position by a byte
only every 127 appends. No position ends in a zero byte, so one more
always fits. Two writers that insert at the same place at once may mint
the same position; birth then orders them, the same way everywhere.

A reorder keeps the longest run of siblings already in the new order
where they are and gives every other one a position between its kept
neighbours: moving one page is one set.

Two moves made at once can put a folder inside its own child. A tree is
read from its root down, at most 64 deep, each object once, so such a
cycle is cut off from the root rather than looped through.

## Designed, not built

- **Encryption, per notebook, optional.** A notebook key encrypts each
  pack's payload (XChaCha20-Poly1305), and flag bit 0 says so. The header
  stays clear so a server can route and verify without reading ink. Today
  an encrypted pack is refused by its flag.
- **Sharing from a clean snapshot.** The snapshot is what a `.spud` is made
  of (*A notebook in a file*); joining is not built. A member who joins gets one snapshot
  patch, the notebook as it is at the share, signed by the sharer, and
  every patch after it. History from before the share, ink erased before
  it included, never reaches them. For an encrypted notebook the share
  also turns the key, so files obtained elsewhere stay unreadable.
- **Remove permanently.** A purge is a patch naming objects; every device
  that applies it deletes their values from `patches` and `fields` and
  keeps only stamps, so the merge still converges. It cannot take back
  what a collaborator already synced, and the app says so when it is used.
  What is built is local: deleting a notebook for good drops its scope,
  every patch and what it won, from this space alone.
- **Compaction** of erased ink is not done. The log keeps every stroke
  ever drawn; about 350 bytes each. Nothing in the format stops adding it.
