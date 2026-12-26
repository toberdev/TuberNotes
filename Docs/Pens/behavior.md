# What the pens must do

This says what goes in, what comes out, and what callers
count on. Every fixed number is a letter here, such as `F₀`, and its value is in
[numbers.md](numbers.md). Published methods are cited as
[1] to [12], listed at the end.

**Units.** Places and widths are in page points, 1/72 inch, with y down. Time is in
seconds. "Width" is the whole width of the line and "half-width" is half of it.
Force is a share of the most the Pencil reports, 0 to 1.

---

## 1. The pens and their settings

Four pens: 0 fountain pen, 1 ball pen, 2 brush pen, 3 highlighter. Four brush
versions, 1 to 4. A stroke keeps the version it was written with, and is always
drawn by it. New strokes are written with version 4.

| Setting | Range | Which pens read it | What it does |
|---|---|---|---|
| width | over 0, in mm | all | the line's width at ordinary force |
| tip sharpness | 0 to 1 | fountain | how pointed both ends are; 0 is round |
| pressure sensitivity | 0 to 1 | fountain, brush | how much force changes the width |
| tip flatness | 0 to 1 | fountain | how much thinner the line is along the nib's edge |
| stabilization | 0 to 1 | all | how much the line is smoothed |

A pen ignores a setting it does not read, whatever its value. A value outside its
range stops the program. In a page's brush the width is whole micrometres and the
other settings are whole thousandths.

The ball pen and the highlighter are one width, exactly the width set, at every
force, speed and direction, with round ends.

`W` below is the width in points: millimetres × 72 / 25.4.

The pens as they come (width presets thinnest first, the middle one the default):

| Pen | Widths, mm | Sharpness | Sensitivity | Flatness | Stabilization |
|---|---|---|---|---|---|
| fountain | 0.3, 0.45, 0.75 | 0.5 | 0.5 | 0.33 | 0 |
| ball | 0.2, 0.35, 0.6 | 0 | 0.5 | 0 | 0.1 |
| brush | 0.6, 1, 1.5 | 0 | 0.5 | 0 | 0 |
| highlighter | 3, 5, 8 | 0 | 0.5 | 0 | 0.3 |

---

## 2. A stroke's life

### Begin
Nothing is drawn.

### Samples arrive
The Pencil's real samples come oldest first, some each frame, sometimes none.

- **Each is rounded first, and only the rounded sample is used.** The time is
  counted from the stroke's first sample, in 0.1 ms steps, and never under 0. The
  place is in steps of 1/1024 point. Force is in steps of 1/65535, held to 0 to 1.
  The angles are in steps of 1/65535 of a full turn, brought into one turn.
  The multiplication for force and angles is in single precision, and halves round away from
  zero. A force or angle that is not a finite number, infinity included, counts as 0. Only
  finite forces are held to 0 to 1. `InkPoint` in `record.rs` already does this both ways, and
  that file stays as it is.
- **Every sample is kept** in the list the page saves, even one that has no effect
  on the line. Altitude, azimuth and roll are kept and never change what is drawn.
- A place that is not a number stops the program.
- A sample no later than the one before it counts as no time passing.

### Predictions arrive
The Pencil's guesses at what comes next replace the last guesses. An empty list
clears them.

- **Only the first is drawn.** The others are ignored. If the first is no place at
  all, none is drawn.
- It is rounded as a sample is, and is drawn as one more guide point (section 4)
  past the end of the line. Its width is the smoothed width b (section 3) the
  newest sample in use had when the prediction was given, with the start taper (section 6).
  It keeps that width until the next predictions, even if a final force comes meanwhile.
- It is left out if it is closer than `D₁` to the newest sample in use (section 3).
- It is never settled, never kept, and never changes any other part of the line but
  the bend into it.
- Before the first real sample, predictions do nothing.
- The app always gives new predictions, or an empty list, with new samples.

Drawing predicted touches and discarding them is Apple's published advice [1].

### A force turns out different
A sample can be marked as carrying the Pencil's estimate of its force. The final
force comes later, by the sample's number, counted from 0 over every real sample.

- From then on, the line is what it would have been had the final force come with
  the sample, and the kept sample has the final force. The one exception is a
  prediction on screen, which keeps the width it has.
- To make that possible, no ink whose width still depends on an estimate may
  settle.
- **An estimate is not waited for forever.** Once `H` or more samples in use have
  come after it, checked each time samples arrive, the estimate is final. A force
  that comes later than that is ignored, and the kept sample keeps the estimate.
  A sample that is not in use (section 3) is the same, counted over all samples.
- A force for a sample that was not marked, or that was already given its final
  force, is ignored. A sample number the stroke never had stops the program.
- Version 1 is never drawn with estimates. The engine stops the program if
  it is.

This is how Apple describes estimated properties and their updates [2].

### Finish
- Predictions go. Estimates still waiting are final.
- The line is the live line as it was without the prediction. **Nothing moves when
  the pen lifts.** Only the end taper is new, and a tap's change of width
  (both section 6).
- All of it is settled, and the moving list is empty.
- A stroke with no samples finishes with nothing drawn and nothing kept.
- Finishing twice is harmless. Adding a sample, a prediction or a force after it
  stops the program.

### Cancel
The stroke is freed without finishing. There is nothing else to it.

### Drawn again
A stroke drawn from its kept samples, all given at once and finished, is the
stroke that was drawn live: the same place and width at every point. How the
samples were cut into frames, and which predictions came and went, leaves no trace.
The one exception is a version 1 tap: drawn live, its triangles also hold the tapered first
disc, inside the whole dot.

---

## 3. Which samples are in use, and their widths

**Versions 1 to 3** leave out of the line any sample closer than `D₁` to the last
one in use. The first is always in use. A sample left out changes neither speed nor
width, and the time to the next one in use is counted from the last one in use.
Versions 2 and 3 remember the newest left-out sample until another is in use: the
line is still drawn on to it (section 5). Version 1 forgets it, so its line can stop
up to `D₁` short of the nib.

**Version 4** uses every sample.

Below, samples 1 to n are those in use, with place pᵢ, time tᵢ and force fᵢ.
"Speed" from one to the next is distance over time, at most `V_max`. When no time
has passed there is no speed to read, and whatever follows speed stays as it was.

### Width at a sample

**wᵢ = W × force part × nib part × speed part**

**Force part, versions 2, 3 and 4.** 1 + S × g(f), where

- g(f) = (f / F₀)^A − 1 below ordinary force `F₀`: −1 at no force, 0 at ordinary
- g(f) = ((f − F₀) / (F₁ − F₀))^B from there to a firm press `F₁`
- g(f) = 1 past `F₁`
- S = S_pen × (Q + (1 − Q) × sensitivity). `S_pen` is one number for the fountain
  pen and one for the brush, and 0 for the other two.

A width that swings an even share either side of the set width is what
perfect-freehand calls thinning [3].

**Force part, version 1.** With d(f) = M + (1 − M) × min(1, G × f)^C, it is
1 + 2 × sensitivity × (d(f) / d(F₀) − 1), and never under `P_min`. `M`, `G` and `C`
differ between the fountain pen and the brush.

**Nib part**, for the fountain pen; 1 for the others. A flat nib draws as an ellipse
would: a line's width is the distance between the ellipse's two tangents along the
line [4]. With e = 1 − (1 − E) × flatness and a the angle between the way the pen
moves and the nib's edge, it is

√(sin² a + e² cos² a) ÷ ((1 + e) / 2)

The edge lies at 45 degrees, down and to the right: a stroke going that way, or
straight back, is thinnest, and one going up and to the right is widest. At
flatness 0 it is 1.

- The first sample's nib part is 1.
- Versions 1 to 3 take the way the pen moves from the last sample in use to this one.
- Version 4 takes it from an earlier place, at first the first sample's. When a
  sample is `D₁` or more from that place, its way is from there to the sample, and
  the sample becomes the new place. Until then the nib part stays what it was for
  the sample before.

**Speed part**, version 1 only: 1 / (1 + K × v / 1000). `K` is 0 for the ball pen and
the highlighter. v starts at 0 and, at each sample after the first, moves the share
`R` of the way to the speed just measured, before it is used.

### Width, smoothed

- **Version 1:** b₁ = w₁, then bᵢ = bᵢ₋₁ + J × (wᵢ − bᵢ₋₁). `J` differs by pen. This
  is exponential smoothing [5].
- **Versions 2, 3 and 4:** bᵢ is the mean of the newest `A₀` widths w, or of all there
  are. A final force therefore changes the width at its own sample and the next
  `A₀` − 1.

---

## 4. Where the line goes: the guide points

The line is a smooth curve led by **guide points**, each a place and a width. A
finished stroke's guide points are what `ink_stroke_knots` returns. The first is the
first sample. Once a guide point is made it never moves.

### Versions 1 and 2: an average, then a 1€ filter

One guide point for each sample in use:

1. m is the mean place of the newest `A₀` samples in use, or of all there are.
2. The guide point moves from the last one toward m by the share
   1 − e^(−2π × c × Δt), with Δt the time since the last sample in use. This is a
   low-pass filter with cutoff c, in its exact form for uneven sampling [5].
3. The cutoff rises with speed: c = c₀ + β × v. A cutoff that rises in a straight line
   with speed is the 1€ filter [6]. With u = (stabilization − 0.1) / 0.9,
   c₀ = c₀(10%) × (c₀(100%) / c₀(10%))^u, and β the same way from its two values. u is
   not held to 0 to 1, so below 10% both go on rising.
4. The filter's speed v starts at 0. At each sample after the first it first moves the
   share 1 − e^(−Δt / T_v) of the way to the speed just measured, and is then used.

At stabilization 0 there is no filter: the guide point is m. At any other setting,
samples with no time between them leave the guide point where it is, and it is
still a guide point.

### Version 3: a plain average

One guide point for each sample in use: the mean place of the newest k of them, a moving
average [6, 7]. The setting gives a count, with N₁₀₀ the count at 100%:

N = A₀ + round((N₁₀₀ − A₀) × √stabilization)

k is N, or the number of samples in use so far if that is fewer. Past the newest `A₀`, only
samples close in time count: going back from the newest, stop at the first that is more than
k × `Tₐ` older than it. That is k and not N, so early in a stroke the time
allowed is shorter. Two times can be exactly that far apart, and then rounding decides.
The newest `A₀` always count.

### Version 4: an average over a stretch of time

With N as in version 3, before any limit to the samples there are:

- The stretch is T = N × `D₁` / v, but at least N × `T₁` and at most N × `Tₐ`. v is the
  filter's speed of step 4 above, and at least 0.001. A pen that moves less than
  `D₁` a sample is averaged for longer, up to twice as long.
- Going back from the newest sample, those no older than T − `T₁` / 2 count, up to
  round(T / `T₁`) of them. The newest always counts.
- The guide point is their mean place, and is only made if it is `D₂` or more from the
  last one. The first sample's guide point is always made.

Averaging over a time and not a count, and smoothing more when the pen is slow, are
both in Google's published stroke modeler [7].

### What the smoothing comes to
- Shapes drawn by draw and hold come as samples a second apart. Version 4 averages none of them,
  so the guide points are the samples. A corner of 90 degrees or less
  is still rounded by the curve (section 7), so a held shape's samples come close together
  beside each corner.
- At 100%, versions 3 and 4 keep over 85% of the size of a loop 2.4 points in radius
  written at 50 points a second, and version 4 leaves under a quarter of a 10 Hz tremor.
  Version 2 at 100% nearly closes that loop; it must go on doing so.

---

## 5. From the last guide point to the nib

The smoothed line trails the pen. Each frame, and once more at the finish, the line is
carried on from the last guide point to the pen by more guide points. Until the finish
these are only for that frame. Krita calls the same idea Finish Line [8], and Google's
modeler models the stroke's end [7].

**Version 1.** Let d be the distance from the last guide point to the newest sample in
use. If d is under `D₁`, nothing is added. Otherwise the pen's own samples are: the
longest run of the newest samples in use whose length along the samples, from the
run's first to the newest, is under d. The first sample of the stroke is never in it.
The newest always is. On a straight, even line that length can equal d exactly, and rounding
then decides whether one more is added. Far from the page's corner, where
single precision is coarser, two nearly equal lengths can go either way as well. Each has its own
smoothed width b.

**Version 2.** As version 1, but when d is under `D₁` and over 0 the newest sample in
use is added alone. Then, if a left-out sample is remembered and is not where the line
now ends, it is added, with the width b of the newest in use.

**Version 3.** With n samples averaged for the last guide point, add the average that version 3
would make
with k at n − 1, then n − 2, and so on to 1, each of those numbers taking the place of k in the
time limit too. One in the same place as the point before it is
left out. Then the remembered left-out sample, as in version 2. All have the width b of
the newest sample in use.

**Version 4.** With n samples averaged at the newest sample, whether or not that made a
guide point, take n − `Z`, then `Z` fewer each time, and end with 1: 8 gives 5, 2 and 1,
and 4 or fewer gives 1. For each, add the
plain mean of that many of the newest samples, with no time limit. One that is `D₂` or
less from the point before it is left out, except the last, which is left out only when
it is in the same place. Last, if the line does not end on the newest sample, add it.
All have the width b of the newest sample.

**So the live line ends on the newest sample** in versions 2, 3 and 4, at every
setting, and on the prediction if there is one.

---

## 6. The ends

Each guide point's width is its smoothed width b, times the start taper, times, once
the stroke is finished, the end taper. s is the distance along the straight lines
joining the guide points.

A taper of length L with tip share ρ gives, at a distance s from its end,

ρ + (1 − ρ) × u × (2 − u), with u = s / L, and 1 from L on

That easing is perfect-freehand's for the start of a line [3].

| Pen | Start length | End length | ρ |
|---|---|---|---|
| fountain | `L₁` × W × sharpness | `L₂` × W × sharpness | 1 − `Y` × sharpness |
| brush | `L₃` × W | `L₄` × W | `ρ_b` |
| ball, highlighter | 0: no taper | 0 | 1 |

- **Start taper:** s is from the first guide point. It is there live, from the first
  frame, and applies to the points of section 5 and to the prediction.
- **End taper:** s is from the last guide point, back along the line. It appears at the
  finish. So the stretch it can reach must not settle before then.
- The end taper is never applied to the first guide point in version 1, nor to the first two
  in versions 2, 3 and 4. This exception only
  shows in a very short stroke.

### Taps and dashes
- **Versions 2, 3 and 4:** when the finished line, measured as s is from the first guide
  point to the last, is shorter than `L_tap`, or had no more
  than two samples in use, it has no tapers at all: every guide point has its smoothed
  width b. So a tap is one round dot as wide as its force gives, and two samples make a
  bar with round ends. SVG draws a line of no length with round caps the same way [9].
- **Version 1:** when a finished line is shorter than `L_tap` and the pen has a start
  taper, a whole dot of width b₁ is drawn at the first sample as well, and the first
  guide point is given that width. The rest keep their tapers. In the triangles the dot comes
  straight after the first disc,
  which had already settled with its taper. The line drawn again has no extra point.
- Until the finish, a tap is drawn as the start of any stroke is, with the start taper.
- Samples all in one place are one dot.

---

## 7. The curve through the guide points

Points Q₀ to Q_m are the guide points, those of section 5 and, live, the prediction.
One point is one dot.

**Version 1: a centripetal Catmull–Rom spline** [10, 11], through every point. At each end
the missing neighbor is the end point itself. The spline's parameter grows by the
square root of the distance between points, and by at least `ε`. The width runs evenly
with the parameter from one point's to the next's.

**Versions 2, 3 and 4: quadratic pieces that join at midpoints**, which is the uniform
quadratic B-spline [12]. There is one piece for each point but the first and last, with
that point as its control. It runs from halfway to the point before to halfway to the
point after. The first piece starts on Q₀ and the last ends on Q_m. Two points make a
straight line. The width follows the same quadratic as the place.

**A corner stays sharp**, in versions 2, 3 and 4. Where the line turns by more than 90
degrees at a point, that piece is two straight lines, to the point and away from it,
with the width running evenly along each. A point in the
same place as a neighbor makes no corner. Exactly 90 degrees is not a corner, and a held
square is exactly that: test the sign of the two steps' dot product, not a rounded angle.

### The points given out
The curve is given out as discs, close enough together that straight joins between them
follow it. For each piece, or each straight line of a corner, the count is a length
divided by the pen's spacing `Δ`, rounded up, at least 1 and at most `X`, at even steps
of the parameter, with the piece's own start left out and its end included. The length is

- in version 1, the straight distance between the two points
- in versions 2 to 4, from start to control plus control to end
- for a corner's line, its own length

The first disc is Q₀. **Use this rule and these spacings.** A length within rounding of a whole number of
spacings may go either way. They decide how far the
straight joins cut inside a tight bend, by up to about a tenth of a point on
the tightest, and existing tests count the discs.

---

## 8. What is handed over

### Two lists of triangles
Each stroke has a settled list and a moving list. The app draws both, every frame.

- **Settled ink never moves.** The settled list only grows, and what is in it never
  changes by a single bit. The app copies only its new end to the graphics card.
- The moving list is everything else, made again each frame and copied whole. It must
  stay short however long the stroke is, so settle ink as soon as nothing to come can
  change it: not a new guide point, not a final force, not the end
  taper and not, in versions 2 to 4, the tap rule of section 6. Settling a
little less or more is allowed. Settling ink that later has to change is not.
- Together they are the whole line, in order: settled first, then moving, with no gap
  between them.

Every three corners are one triangle, and corners are finite. The lists are made of two
things, in order along the line:

- **A disc**: a fan of triangles, each the centre and then two neighboring corners on the
  rim, in order. The first rim corner is at +x and they go toward +y. The last comes back to the
  first. It has the half-width × `U` rounded up as its number of sides, at least 10 and at
  most 32.
- **A join** from the disc before: two triangles, as wide at each end as the disc there,
  square to the line between the centres. With (aₗ, aᵣ) and (bₗ, bᵣ) its corners, they are
  aₗ aᵣ bₗ and bₗ aᵣ bᵣ. Left is the side 90 degrees from the way of travel, turning from +x
  toward +y. No join is made between centres less than 0.000001 point apart.

So the list reads: disc, then join and disc for every point after. Overlaps are fine, as a
stroke is drawn in one flat color. Everywhere nearer the line than its half-width must be
covered.

### The line drawn again
From a stroke's kept samples the engine gives the same line as points with half-widths:
the discs' centres, first to last. The page is drawn, erased, hit-tested and exported from
these, so neighbors must be no more than a point or so apart. Only past `X` steps in one
piece may they be further.

### When something is wrong
A misuse stops the program at the call. It is never put right quietly.

### Speed
A new frame must not cost more when the stroke gets longer. Once a stroke's memory has
grown, a frame should not ask for more.

---

## 9. The functions

The app calls these C functions. Names, types and layouts must not change.

```c
typedef struct { float x, y; double t; float force, altitude, azimuth, roll; } InkSample;
typedef struct { float x, y; } InkVertex;            // a triangle's corner
typedef struct { float x, y, r; } InkKnot;           // a place and a half-width
typedef struct { uint32_t kind; float width_mm, tip_sharpness, pressure_sensitivity,
                 tip_flatness, stabilization; } InkPenSettings;
typedef struct { uint32_t t; int32_t x, y; uint16_t force, altitude, azimuth, roll; } InkPoint;
typedef struct { uint32_t kind, version, rgba, width_um; uint16_t tip_sharpness,
                 pressure_sensitivity, tip_flatness, stabilization;
                 uint32_t line; } InkBrush;             // 0 solid, 1 dashed, 2 dotted

InkPenSettings ink_pen_defaults(uint32_t kind);
float          ink_pen_width_preset(uint32_t kind, size_t index);   // index 0 to 2
uint32_t       ink_pen_settings(uint32_t kind);    // bits: 1 sharpness, 2 sensitivity,
                                                   //       4 flatness, 8 stabilization
InkStroke     *ink_stroke_begin_brush(InkBrush brush);
void           ink_stroke_add_expecting(InkStroke *, const InkSample *, const bool *estimated, size_t count);
void           ink_stroke_update_force(InkStroke *, size_t index, float force);
void           ink_stroke_predict(InkStroke *, const InkSample *, size_t count);
void           ink_stroke_finish(InkStroke *);
const InkVertex *ink_stroke_stable(InkStroke *, size_t *count);     // settled
const InkVertex *ink_stroke_tail(InkStroke *, size_t *count);       // moving
const InkPoint  *ink_stroke_points(InkStroke *, size_t *count);     // the kept samples, live too
void           ink_stroke_free(InkStroke *);
```

Lists returned belong to the stroke and hold until the next call that changes it. A
count of 0 may come with a null list, going in. A null stroke stops the program. One
stroke is never used from two threads at once; different strokes are.

These are in the header and tested, but the app does not call them:
`ink_points_per_mm`, `ink_stroke_begin(InkPenSettings)`, `ink_stroke_add` (every force
final), `ink_stroke_knots` (the finished guide points, tapers included),
`ink_mesh(kind, version, knots, count, *out)` and `ink_curve(…)`, which make the triangles
and the points of a finished line from its guide points, and `ink_vertices_free` and
`ink_knots_free`, which free what those two return.

### What the rest of the crate uses
The files beside the engine (`record.rs`, `mask.rs`, `shape.rs`, `fill.rs`, `log/`) stay.
They use these from it, and the crate's public names must include all but the last group:

| Name | What it is |
|---|---|
| `InkSample`, `InkVertex`, `InkKnot`, `InkPenSettings` | the structs above, `Copy`, `Debug`, `PartialEq` |
| `InkSweep { ax, ay, bx, by, radius }` | an eraser's move, five `f32`, `repr(C)`; only its type lives here |
| `InkPenKind` | `Fountain`, `Ball`, `Brush`, `Highlighter` = 0 to 3; `from_raw(u32)`, `width_presets() -> [f32; 3]`, `settings() -> u32`, `curve_spacing() -> f32` |
| `INK_SETTING_TIP_SHARPNESS`, `_PRESSURE_SENSITIVITY`, `_TIP_FLATNESS`, `_STABILIZATION` | the bits above |
| `POINTS_PER_MM`, `ORDINARY_FORCE` | 72 / 25.4 and `F₀` |
| `InkPenSettings::defaults(kind)`, `.style()` (version 4), `.style_for(version)` | a pen ready to draw with |
| `InkPenStyle` | what those return: `Copy`, `Debug`, `PartialEq`, with `width`, `taper_start` and `taper_end` readable, in points. `shape.rs` adds the two taper lengths to a closed shape so its ends overlap |
| `InkStroke::new(style)`, `add`, `add_expecting`, `update_force`, `predict`, `finish`, `stable`, `tail`, `points` | as the C functions |
| `InkStroke::add_points(&[InkPoint])` | kept samples, for drawing again |
| `InkStroke::kept() -> &[InkKnot]` | the finished guide points |
| `stroke_curve(kind, version, &[InkKnot], &mut Vec<InkKnot>)` | the points of section 7 from finished guide points |
| `stroke_mesh(kind, version, &[InkKnot], &mut Vec<InkVertex>)` | their triangles |
| `InkStroke::live_points`, `newest_knot`, `drawn_curve` | only for the measuring programs in `examples/`: the live guide points as (number, x, y, predicted), the newest guide point, and the centre line now without the prediction |
| crate-private: `distance(ax, ay, bx, by)`, `distance_to_segment(px, py, ax, ay, bx, by)`, `slice`, `boxed`, `unbox`, `TAU`, and `InkPieces { shape: InkShape }` with its C functions (`ink_pieces_count`, `ink_piece`, `ink_piece_cuts`, `ink_pieces_capsules`, `ink_pieces_release_lists`, `ink_pieces_free`) | plumbing that lives in the same file as the engine but is no part of the pens |

`curve_mesh` in `record.rs` turns points into the triangles of section 8 and calls the
engine's own disc and join to do it. It will need a small change to call the new ones.

---

## 10. Dashed and dotted lines

A page's brush says whether its line is solid, dashed or dotted, in every version. The
line itself is the solid one's to the last bit: the same guide points, widths, tapers and
curve. Only which stretches of it have ink differs.

- The pattern is measured along the curve's points, from the stroke's first, in `W`. A
  dash goes from one centre to another `I₁` further on, and the next begins `I₂` after it
  began. A dot is a dash of no length, one disc. The ends are the discs' own round ones,
  so a dash looks `W` longer than that and the gap after it `W` shorter.
- Where a dash begins or ends between two points, there is a disc between them, its
  half-width between theirs.
- `W` is never taken under `I₀`.
- The pattern goes by `W` and not by how wide the line is there: the end taper changes
  that when the pen lifts, and the dashes would move.
- Only what came before a point decides whether it has ink, so ink settles when the solid
  line's does, and the line drawn again has its dashes where they were.
- Each dash is a piece of its own: the triangles of the pieces, one after another, are
  the settled ones. An erase takes discs and never moves a dash.
- The live line may end short of the newest sample, in a gap.

---

## Published sources

Each was opened on 24 December 2026.

1. Apple, [Minimizing latency with predicted touches](https://developer.apple.com/documentation/uikit/minimizing-latency-with-predicted-touches)
2. Apple, [UITouch.estimationUpdateIndex](https://developer.apple.com/documentation/uikit/uitouch/estimationupdateindex)
3. Ruiz, [perfect-freehand](https://github.com/steveruizok/perfect-freehand), MIT licence: `thinning`, and the easing of the start taper
4. Wikipedia, [Ellipse](https://en.wikipedia.org/wiki/Ellipse): the tangents y = mx ± √(m²a² + b²)
5. Wikipedia, [Exponential smoothing](https://en.wikipedia.org/wiki/Exponential_smoothing): smoothing factor 1 − e^(−Δt/τ). A cutoff c is τ = 1 / (2πc), as in [6]
6. Casiez, Roussel and Vogel, [1€ Filter](https://hal.science/hal-00670496), CHI 2012. It also describes the moving average
7. Google, [Ink Stroke Modeler](https://google.github.io/ink-stroke-modeler/): wobble smoothing, a moving average over a stretch of time; stroke end
8. Krita manual, [Freehand Brush Tool](https://docs.krita.org/en/reference_manual/tools/freehand_brush.html): Stabilizer, Finish Line
9. W3C, [SVG 2, stroke-linecap](https://www.w3.org/TR/SVG2/painting.html#StrokeLinecapProperty)
10. Wikipedia, [Centripetal Catmull–Rom spline](https://en.wikipedia.org/wiki/Centripetal_Catmull%E2%80%93Rom_spline), which gives Barry and Goldman's way to work it out
11. Yuksel, Schaefer and Keyser, *Parameterization and applications of Catmull–Rom curves*,
Computer-Aided Design 43(7), 2011. Cited by [10]; I could not open the paper itself
12. Joy, [Chaikin's Algorithms for Curves](https://www.cs.unc.edu/%7Edm/UNC/COMP258/LECTURES/Chaikins-Algorithm.pdf); and Android's [FingerPaint.java](https://android.googlesource.com/platform/development/+/refs/heads/main/samples/ApiDemos/src/com/example/android/apis/graphics/FingerPaint.java), which draws a finger's line exactly this way
