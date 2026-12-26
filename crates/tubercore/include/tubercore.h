// The C boundary of tubercore (src/lib.rs). Written by hand: keep it in step
// with the `extern "C"` functions and `#[repr(C)]` structs there.
#ifndef TUBERCORE_H
#define TUBERCORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    float x;
    float y;
    double t;
    float force;
    float altitude;
    float azimuth;
    float roll;
} InkSample;

typedef struct {
    float x;
    float y;
} InkVertex;

// One knot of a finished stroke, as a page keeps it: a point on the
// centre line, in page points, and the half-width drawn there.
typedef struct {
    float x;
    float y;
    float r;
} InkKnot;

// An eraser's move from (ax, ay) to (bx, by), radius points either side.
typedef struct {
    float ax;
    float ay;
    float bx;
    float by;
    float radius;
} InkSweep;

// An InkPenKind number: 0 fountain pen, 1 ball pen, 2 brush pen,
// 3 highlighter.
typedef struct {
    uint32_t kind;
    float width_mm;
    float tip_sharpness;
    float pressure_sensitivity;
    float tip_flatness;
    float stabilization;
} InkPenSettings;

// The notebook format's stroke record (src/record.rs): whole numbers.
typedef struct {
    uint32_t t;        // 0.1 ms after the stroke's first sample
    int32_t x;         // 1/1024 page point
    int32_t y;
    uint16_t force;    // over the most the device reports, 0 to 65535
    uint16_t altitude; // over a full turn, 0 to 65535
    uint16_t azimuth;
    uint16_t roll;
} InkPoint;

// How a stroke's line is drawn along its length (src/dash.rs).
#define INK_LINE_SOLID 0u
#define INK_LINE_DASHED 1u
#define INK_LINE_DOTTED 2u

typedef struct {
    uint32_t kind;
    uint32_t version;
    uint32_t rgba;     // red highest
    uint32_t width_um;
    uint16_t tip_sharpness;        // thousandths
    uint16_t pressure_sensitivity;
    uint16_t tip_flatness;
    uint16_t stabilization;
    uint32_t line;                 // INK_LINE_*
} InkBrush;

typedef struct {
    int32_t a, b, c, d; // 1/65536
    int32_t tx, ty;     // 1/1024 page point
} InkTransform;

// What an erase does to the ink under it (src/mask.rs): the standard
// eraser takes the line's whole width where it touches; the precision
// eraser cuts the line along its own outline.
#define INK_ERASE_STANDARD 0u
#define INK_ERASE_PRECISE 1u

typedef struct {
    uint32_t radius;   // 1/1024 page point
    uint32_t first;
    uint32_t count;
    uint32_t kind;     // INK_ERASE_*
} InkArea;

typedef struct {
    int32_t x;
    int32_t y;
} InkPlace;

typedef struct {
    uint8_t id[16];
    InkBrush brush;
    int64_t created_ms;
    InkTransform transform;
    const InkPoint *points;
    size_t point_count;
    const InkArea *areas;
    size_t area_count;
    const InkPlace *places;
    size_t place_count;
} InkStrokeRecord;

typedef enum {
    InkBrushFaultNone = 0,
    InkBrushFaultUnknownPen = 1,
    InkBrushFaultNewerVersion = 2,
    InkBrushFaultBadWidth = 3,
    InkBrushFaultBadSetting = 4,
} InkBrushFault;

typedef enum {
    InkReadFaultNone = 0,
    InkReadFaultTruncated = 1,
    InkReadFaultUnknownFormat = 2,
    InkReadFaultOverflow = 3,
    InkReadFaultBadBrush = 4,
    InkReadFaultNewerBrush = 5,
    InkReadFaultBadSamples = 6,
    InkReadFaultBadMask = 7,
    InkReadFaultBadTransform = 8,
} InkReadFault;

// One move of a precise erase, in the stroke's own coordinates: the ink
// within r of the segment from (ax, ay) to (bx, by) is cut away.
typedef struct {
    float ax;
    float ay;
    float bx;
    float by;
    float r;
} InkCapsule;

// What carves one knot of a piece, its disc and the quad to the next: count
// capsules from first. covered is 1 when a capsule holds the whole disc.
typedef struct {
    uint32_t first;
    uint32_t count;
    uint32_t covered;
} InkKnotCut;

typedef struct InkStroke InkStroke;
typedef struct InkCurve InkCurve;
typedef struct InkPieces InkPieces;
typedef struct InkPageWriter InkPageWriter;
typedef struct InkPageReader InkPageReader;

InkPenSettings ink_pen_defaults(uint32_t kind);
float ink_pen_width_preset(uint32_t kind, size_t index);
// Which settings the pen reads, as INK_SETTING_* bits; it ignores the rest.
#define INK_SETTING_TIP_SHARPNESS 1u
#define INK_SETTING_PRESSURE_SENSITIVITY 2u
#define INK_SETTING_TIP_FLATNESS 4u
#define INK_SETTING_STABILIZATION 8u
uint32_t ink_pen_settings(uint32_t kind);
float ink_points_per_mm(void);
InkStroke *ink_stroke_begin(InkPenSettings settings);
void ink_stroke_add(InkStroke *stroke, const InkSample *samples, size_t count);
// As ink_stroke_add, with a flag a sample: true for one whose force is the
// Pencil's estimate. Its final force comes through ink_stroke_update_force,
// by its index among every sample the stroke was given, from 0.
void ink_stroke_add_expecting(InkStroke *stroke, const InkSample *samples, const bool *expecting, size_t count);
void ink_stroke_update_force(InkStroke *stroke, size_t index, float force);
void ink_stroke_predict(InkStroke *stroke, const InkSample *samples, size_t count);
void ink_stroke_finish(InkStroke *stroke);
const InkVertex *ink_stroke_stable(InkStroke *stroke, size_t *count);
const InkVertex *ink_stroke_tail(InkStroke *stroke, size_t *count);
void ink_stroke_free(InkStroke *stroke);
const InkKnot *ink_stroke_knots(InkStroke *stroke, size_t *count);
InkStroke *ink_stroke_begin_brush(InkBrush brush);
const InkPoint *ink_stroke_points(InkStroke *stroke, size_t *count);

// A page's appearance: its paper, and the colour a pen is drawn in on it.
// Colours are RGBA, red in the high byte. The twin is its own inverse.
uint32_t ink_night_twin(uint32_t rgba);
uint32_t ink_pen_rgba(uint32_t kind, uint32_t rgba, bool dark);
uint32_t ink_paper_rgba(bool dark);

// Colors to write with. A highlight is as light as any other on white paper; a
// legible color has the contrast asked for, 4.58 at most, with the paper; and a
// tint is a color as a person mixes one, its hue in turns and the rest shares.
typedef struct {
    double hue;
    double vividness;
    double lightness;
} InkTint;
uint32_t ink_highlight(uint32_t rgba, double opacity);
uint32_t ink_legible(uint32_t rgba, uint32_t paper, double least);
InkTint ink_tint(uint32_t rgba);
uint32_t ink_tint_rgba(InkTint tint);

// The few colors a photo is made of, the one there is most of first, written to
// `colors`, which has room for `most`. How many there were.
size_t ink_photo_colors(const uint32_t *pixels, size_t count, uint32_t *colors, size_t most);

// Kept strokes. Every list returned is the caller's to free, once.
InkVertex *ink_mesh(uint32_t kind, uint32_t version, const InkKnot *knots, size_t count, size_t *out_count);
void ink_vertices_free(InkVertex *vertices, size_t count);
InkKnot *ink_curve(uint32_t kind, uint32_t version, const InkKnot *knots, size_t count, size_t *out_count);
void ink_knots_free(InkKnot *knots, size_t count);

// Stroke records.
InkBrushFault ink_brush_check(InkBrush brush);
uint32_t ink_brush_version(void);
InkReadFault ink_record_check(const InkStrokeRecord *record);
InkPieces *ink_record_pieces(const InkStrokeRecord *record);
// A record's curve before its mask, and what its mask leaves of that curve:
// a stroke erased again is masked again from the curve, not drawn again
// from its samples. The record's transform is never read.
InkCurve *ink_record_curve(const InkStrokeRecord *record);
InkPieces *ink_curve_shape(const InkCurve *curve, const InkStrokeRecord *record);
bool ink_curve_touches(const InkCurve *curve, const InkPieces *pieces, InkSweep sweep);
void ink_curve_free(InkCurve *curve);

// The standard eraser's bite past its circle (src/mask.rs, standard_bite):
// stretches of the curve, each its points in the stroke's own coordinates.
typedef struct InkBite InkBite;
InkBite *ink_curve_bite(const InkCurve *curve, const InkPieces *pieces, InkSweep sweep, float reach,
                        const InkKnot *others, size_t other_count);
size_t ink_bite_count(const InkBite *bite);
const InkVertex *ink_bite_path(const InkBite *bite, size_t index, size_t *count);
void ink_bite_free(InkBite *bite);

// Draw and hold (src/shape.rs): the shape a stroke was meant to be, read
// once from its samples, and written back as samples for a pen.
typedef struct InkHeldShape InkHeldShape;
// families: the Families bits Settings allows (src/shape.rs): 1 lines,
// 2 a line's 15 degrees, 4 arcs, 8 rectangles, 16 squares, 32 ellipses,
// 64 circles, 128 triangles and polygons. Null only for a stroke too
// short to be a shape; a bit outside 0xFF aborts.
InkHeldShape *ink_shape_read(const InkSample *samples, size_t count, uint32_t families);
// A ShapeKind: 1 line, 2 arc, 3 polyline, 4 triangle, 5 rectangle,
// 6 polygon, 7 ellipse, 8 circle, 9 curve (lines and arcs in turn).
uint32_t ink_shape_kind(const InkHeldShape *shape);
bool ink_shape_is_open(const InkHeldShape *shape);
void ink_shape_follow(InkHeldShape *shape, float x, float y);
// An open shape's ends as x, y, x, y into ends[4]; false for a closed one.
bool ink_shape_ends(const InkHeldShape *shape, float *ends);
// An open shape's start (start true) or end put at (x, y) exactly.
void ink_shape_meet(InkHeldShape *shape, bool start, float x, float y);
// The open shape joined into one with the stroke whose samples end where
// it starts (before) and the one whose samples start where it ends
// (after), either count 0 for none; closes closes it onto before's start.
void ink_shape_join(InkHeldShape *shape, const InkSample *before, size_t before_count,
                    const InkSample *after, size_t after_count, bool closes);
InkSample *ink_shape_samples(const InkHeldShape *shape, InkBrush brush, InkSample like, size_t *count);
void ink_samples_free(InkSample *samples, size_t count);
void ink_shape_free(InkHeldShape *shape);
size_t ink_pieces_count(const InkPieces *pieces);
const InkKnot *ink_piece(const InkPieces *pieces, size_t index, size_t *count);
// NULL with *count 0 when no precise erase reaches the stroke.
const InkKnotCut *ink_piece_cuts(const InkPieces *pieces, size_t index, size_t *count);
const InkCapsule *ink_pieces_capsules(const InkPieces *pieces, size_t *count);
// Keeps only what ink_curve_touches reads, once the lists are copied.
void ink_pieces_release_lists(InkPieces *pieces);
bool ink_pieces_touch(const InkPieces *pieces, InkSweep sweep);
void ink_pieces_free(InkPieces *pieces);
InkVertex *ink_curve_mesh(const InkKnot *points, size_t count, size_t *out_count);

// Fills (src/fill.rs): an area painted one colour, a stroke record whose
// brush's kind is INK_FILL and whose samples are its outline, a ring a t.
#define INK_FILL 4u
// What is left of one: its outline's points, and where each ring starts
// among them. NULL with *count 0 for a line, and for a fill with nothing
// left. ink_pieces_capsules is what cuts it.
const InkVertex *ink_pieces_outline(const InkPieces *pieces, size_t *count);
const uint32_t *ink_pieces_ring_starts(const InkPieces *pieces, size_t *count);

// Paint bucket: the area of a page its lines close round a tap.
typedef struct InkFill InkFill;
typedef struct {
    const InkCurve *curve;
    const InkPieces *pieces;
    double a, b, c, d, tx, ty; // the stroke's coordinates onto the page
    uint32_t part;             // its stretch of the page's order
} InkFillEdge;
#define INK_FILL_OPEN 0u
#define INK_FILL_AREA 1u  // *index: the lowest part a line round it is in
#define INK_FILL_AGAIN 2u // *index: the fill tapped, among the edges
// zoom is screen points a page point. Any thread, while no edge is freed.
InkFill *ink_fill_find(const InkFillEdge *edges, size_t count, double x, double y, double zoom);
uint32_t ink_fill_found(const InkFill *fill, size_t *index);
const InkPoint *ink_fill_points(const InkFill *fill, size_t *count);
void ink_fill_free(InkFill *fill);

// A page's strokes, encoded. A reader returns NULL and sets *fault when it
// refuses the bytes; it never aborts on what it reads.
InkPageWriter *ink_page_writer_new(void);
void ink_page_writer_add(InkPageWriter *writer, const InkStrokeRecord *record);
const uint8_t *ink_page_writer_bytes(InkPageWriter *writer, size_t *count);
void ink_page_writer_free(InkPageWriter *writer);
InkPageReader *ink_page_reader_new(const uint8_t *bytes, size_t count, InkReadFault *fault);
size_t ink_page_reader_count(const InkPageReader *reader);
InkStrokeRecord ink_page_reader_stroke(const InkPageReader *reader, size_t index);
void ink_page_reader_free(InkPageReader *reader);

// MARK: The space (src/log/ffi.rs; Docs/Format.md)

// Why bytes, or a request, were refused. src/log/codec.rs says each.
typedef enum {
    LogFaultNone = 0,
    LogFaultTruncated = 1,
    LogFaultVarint = 2,
    LogFaultVersion = 3,
    LogFaultTable = 4,
    LogFaultField = 5,
    LogFaultTrailing = 6,
    LogFaultMagic = 7,
    LogFaultHash = 8,
    LogFaultSignature = 9,
    LogFaultWriter = 10,
    LogFaultScope = 11,
    LogFaultNumbering = 12,
    LogFaultEncrypted = 13,
    LogFaultInk = 14,
    LogFaultStorage = 15,
    LogFaultChanged = 16,
    LogFaultMissing = 17,
    LogFaultMoved = 18,
} LogFault;

// Bytes the library made; the caller frees them with tn_bytes_free.
typedef struct {
    uint8_t *bytes;
    size_t count;
} TNBytes;

typedef struct Space TNSpace;
typedef struct TNSets TNSets;

// A space is used from one thread at a time. Identities are 16 bytes.
TNSpace *tn_space_open(const char *path, LogFault *fault);
void tn_space_free(TNSpace *space);
void tn_space_root(const TNSpace *space, uint8_t *out);
void tn_space_writer(const TNSpace *space, uint8_t *out);
void tn_mint(uint8_t *out);
// The identity of a board's tile in a cell: derived, never minted.
void tn_tile_id(const uint8_t *board, int32_t column, int32_t row, uint8_t *out);
// The identity of a table's cell, from its row's and its column's.
void tn_cell_id(const uint8_t *row, const uint8_t *column, uint8_t *out);
// The identity of a page's own ply, from the page's.
void tn_ply_id(const uint8_t *page, uint8_t *out);

TNSets *tn_sets_new(void);
void tn_sets_free(TNSets *sets);
void tn_sets_add(TNSets *sets, const uint8_t *object, const char *field, const uint8_t *value, size_t count, bool present);
LogFault tn_sets_put_ink(TNSets *sets, const TNSpace *space, const uint8_t *page, const uint8_t *ink, size_t count);
// The same for several of a board's tiles, in one diff: count identities,
// then their engine pages end to end, lengths[i] bytes each. refusals[i] is
// why tile i is left as it was, or LogFaultNone.
// root is null, or what all of them are under or are, read in one go.
LogFault tn_sets_put_board_ink(TNSets *sets, const TNSpace *space, const uint8_t *root, const uint8_t *tiles, const uint8_t *ink, const size_t *lengths, size_t count, LogFault *refusals);
LogFault tn_sets_reorder(TNSets *sets, const TNSpace *space, const uint8_t *parent, const uint8_t *ids, size_t count);
uint64_t tn_space_commit(TNSpace *space, const uint8_t *scope, TNSets *sets, uint64_t time_ms, LogFault *fault);

TNBytes tn_space_ink(const TNSpace *space, const uint8_t *page, LogFault *fault);
TNBytes tn_space_inks(const TNSpace *space, const uint8_t *root, LogFault *fault);
TNBytes tn_space_tree(const TNSpace *space, const uint8_t *root, bool dead, uint32_t depth, LogFault *fault);
TNBytes tn_space_placed_below(const TNSpace *space, const uint8_t *root, const char *kind, LogFault *fault);
TNBytes tn_space_living(const TNSpace *space, const uint8_t *objects, size_t count, const char *field, LogFault *fault);
uint64_t tn_space_last_save(const TNSpace *space, const uint8_t *scope, uint64_t *mark, LogFault *fault);
// Several scopes at once, their identities end to end.
LogFault tn_space_drop(TNSpace *space, const uint8_t *scopes, size_t count);
TNBytes tn_space_field(const TNSpace *space, const uint8_t *object, const char *field, bool *found, LogFault *fault);
TNBytes tn_space_local(const TNSpace *space, const char *key, bool *found, LogFault *fault);
LogFault tn_space_set_local(TNSpace *space, const char *key, const uint8_t *value, size_t count);
LogFault tn_space_put_blob(TNSpace *space, const uint8_t *id, const uint8_t *bytes, size_t count);
TNBytes tn_space_blob(const TNSpace *space, const uint8_t *id, bool *found, LogFault *fault);

TNBytes tn_space_seal(const TNSpace *space, const uint8_t *scope, uint64_t first, uint64_t count, LogFault *fault);
size_t tn_space_ingest(TNSpace *space, const uint8_t *pack, size_t count, LogFault *fault);
TNBytes tn_space_version(const TNSpace *space, const uint8_t *scope, LogFault *fault);
// What a cloud folder is filled from: see src/log/ffi.rs for each one's bytes.
TNBytes tn_space_packs(const TNSpace *space, const uint8_t *scope, LogFault *fault);
TNBytes tn_space_relay(const TNSpace *space, const uint8_t *scope, const uint8_t *writer, uint64_t first, LogFault *fault);
size_t tn_space_ingest_all(TNSpace *space, const uint8_t *packs, const size_t *lengths, size_t count, LogFault *fault);
LogFault tn_space_seal_pending(TNSpace *space, const uint8_t *scope, size_t limit);
LogFault tn_space_repack(TNSpace *space, const uint8_t *scope, size_t least, size_t limit);
LogFault tn_space_renew_writer(TNSpace *space);
int64_t tn_space_schema(void);
TNBytes tn_space_strays(const TNSpace *space, LogFault *fault);
LogFault tn_space_join(TNSpace *space, const uint8_t *root, uint64_t time_ms);
void tn_bytes_free(TNBytes bytes);


#endif
