//! A page's ink as objects: a stroke is a `stroke` under its page, its
//! record set once; its transform a field; its mask its live `erase`
//! children, each a standard eraser's `area` or a precision eraser's `cut`
//! (Docs/Format.md, *What the app's objects are*). A board's tile holds its
//! strokes the same way, and so does a sticky note, so `page` below is any
//! of them.

use super::codec::*;
use super::patch::Set;
use super::space::{Space, TreeNode};
use crate::record::*;
use crate::{INK_ERASE_PRECISE, INK_ERASE_STANDARD};
use std::collections::{HashMap, HashSet};

pub const STROKE: &str = "stroke";
pub const TRANSFORM: &str = "transform";
pub const ERASE: &str = "erase";
pub const AREA: &str = "area";
pub const CUT: &str = "cut";

/// An erase's identity: derived from its stroke, its kind and its bytes, so
/// the same erase written twice is one object and needs no identity of its
/// own in the app, and a standard area and a precise cut along the same
/// line are two.
pub fn erase_id(stroke: &Id, field: &str, area: &[u8]) -> Id {
    let label: &[u8] = if field == CUT { b"TuberNotes cut" } else { b"TuberNotes erase" };
    sha256(&[label, stroke, area])[..16].try_into().expect("sixteen bytes")
}

/// A tile's identity: derived from its board and its cell, never minted, so
/// two devices that ink one empty cell at once make one tile.
pub fn tile_id(board: &Id, column: i32, row: i32) -> Id {
    sha256(&[b"TuberNotes tile", board, &column.to_le_bytes(), &row.to_le_bytes()])[..16].try_into().expect("sixteen bytes")
}

/// The identity of a table's cell: derived from its row and its column, so two
/// devices that write in one empty cell make one object.
pub fn cell_id(row: &Id, column: &Id) -> Id {
    sha256(&[b"TuberNotes cell", row, column])[..16].try_into().expect("sixteen bytes")
}

/// The identity of a page's own ply: derived from the page, so two devices that
/// each give a page its first other ply make one of it.
pub fn ply_id(page: &Id) -> Id {
    sha256(&[b"TuberNotes ply", page])[..16].try_into().expect("sixteen bytes")
}

/// The field an erase of this kind is kept under.
fn field_of(kind: u32) -> &'static str {
    if kind == INK_ERASE_PRECISE { CUT } else { AREA }
}

/// The stroke with no transform and no mask: the part that never changes.
fn bare(record: &StrokeRecord) -> StrokeRecord {
    StrokeRecord { transform: InkTransform::IDENTITY, areas: Vec::new(), places: Vec::new(), ..record.clone() }
}

fn areas_of(record: &StrokeRecord) -> Vec<(&'static str, Vec<u8>)> {
    record
        .areas
        .iter()
        .map(|a| (field_of(a.kind), encode_area(a.radius, &record.places[a.first as usize..(a.first + a.count) as usize])))
        .collect()
}

/// The page's live strokes, oldest first, as the engine's records: by the
/// time each record carries, and at one time by birth. A page in the
/// notebook's trash is dead and its strokes are not, so it reads as it did.
pub fn page_ink(space: &Space, page: Id) -> Result<Vec<StrokeRecord>, LogFault> {
    let mut tree = space.tree(page, false)?;
    if tree.is_empty() {
        tree = space.tree(page, true)?;
        // A stroke erased before the page died stays erased: its areas are
        // left without the stroke they follow, and are passed over below.
        tree.retain(|node| node.depth == 0 || node.node.alive);
    }
    let mut records: Vec<StrokeRecord> = Vec::new();
    let mut last: Option<Id> = None;
    for node in tree.iter().skip(1) {
        match (node.depth, node.node.kind.as_str()) {
            (1, STROKE) => {
                records.push(read_stroke(node)?);
                last = Some(node.node.id);
            }
            (1, _) => last = None,
            (2, ERASE) if last.is_some() && node.node.parent == last => {
                read_erase(node, records.last_mut().expect("a stroke before its areas"))?;
            }
            _ => {}
        }
    }
    in_order(records)
}

/// The same for `root` and for every object beneath it that has a stroke, in
/// one read of the tree: a page, its sticky notes and the cells of its tables.
/// Reading each by itself reads the patches they were written in once for each.
/// `root` is always there and first.
pub fn inks(space: &Space, root: Id) -> Result<Vec<(Id, Vec<StrokeRecord>)>, LogFault> {
    let mut tree = space.tree(root, false)?;
    if tree.is_empty() {
        // What was dead under it before it died stays dead, and all in that.
        let mut dead: Option<u32> = None;
        tree = space.tree(root, true)?;
        tree.retain(|node| {
            if dead.is_some_and(|depth| node.depth > depth) {
                return false;
            }
            dead = (node.depth > 0 && !node.node.alive).then_some(node.depth);
            dead.is_none()
        });
    }
    let mut found: Vec<(Id, Vec<StrokeRecord>)> = vec![(root, Vec::new())];
    let mut places: HashMap<Id, usize> = HashMap::from([(root, 0)]);
    let mut last: Option<(Id, usize)> = None;
    for node in tree.iter().skip(1) {
        let Some(parent) = node.node.parent else { continue };
        if node.node.kind == STROKE {
            let at = *places.entry(parent).or_insert_with(|| {
                found.push((parent, Vec::new()));
                found.len() - 1
            });
            found[at].1.push(read_stroke(node)?);
            last = Some((node.node.id, at));
        } else if let Some((_, at)) = last.filter(|(stroke, _)| node.node.kind == ERASE && *stroke == parent) {
            read_erase(node, found[at].1.last_mut().expect("a stroke before its areas"))?;
        } else {
            last = None;
        }
    }
    found.into_iter().map(|(id, records)| Ok((id, in_order(records)?))).collect()
}

fn in_order(mut records: Vec<StrokeRecord>) -> Result<Vec<StrokeRecord>, LogFault> {
    for record in &records {
        record.check().map_err(|_| LogFault::Ink)?;
    }
    records.sort_by_key(|record| record.created_ms);
    Ok(records)
}

/// Adds an erase to the stroke it is under.
fn read_erase(node: &TreeNode, record: &mut StrokeRecord) -> Result<(), LogFault> {
    let (kind, bytes) = match (node.field(AREA), node.field(CUT)) {
        (Some(area), None) => (INK_ERASE_STANDARD, area),
        (None, Some(cut)) => (INK_ERASE_PRECISE, cut),
        _ => return Err(LogFault::Ink),
    };
    let (radius, places) = decode_area(bytes).map_err(|_| LogFault::Ink)?;
    record.areas.push(InkArea { radius, first: record.places.len() as u32, count: places.len() as u32, kind });
    record.places.extend(places);
    Ok(())
}

fn read_stroke(node: &TreeNode) -> Result<StrokeRecord, LogFault> {
    let mut record = decode_stroke_alone(node.field(STROKE).ok_or(LogFault::Ink)?).map_err(|_| LogFault::Ink)?;
    if record.id != node.node.id || record.transform != InkTransform::IDENTITY || !record.areas.is_empty() {
        return Err(LogFault::Ink);
    }
    if let Some(transform) = node.field(TRANSFORM) {
        record.transform = decode_transform(transform).map_err(|_| LogFault::Ink)?;
    }
    Ok(record)
}

/// A stroke as the space holds it, dead or alive.
struct Held {
    alive: bool,
    page: Option<Id>,
    bytes: Vec<u8>,
    transform: InkTransform,
    /// Erase areas by identity, and whether each is live.
    areas: HashMap<Id, bool>,
}

/// The strokes in `tree` by what each is under, or why one of those does not
/// read.
fn held_strokes(tree: &[TreeNode]) -> HashMap<Option<Id>, Result<HashMap<Id, Held>, LogFault>> {
    let mut held: HashMap<Option<Id>, Result<HashMap<Id, Held>, LogFault>> = HashMap::new();
    let mut last: Option<(Id, Option<Id>)> = None;
    for node in tree {
        let parent = node.node.parent;
        if node.node.kind == STROKE {
            last = Some((node.node.id, parent));
            let strokes = held.entry(parent).or_insert_with(|| Ok(HashMap::new()));
            match (held_stroke(node), strokes.as_mut()) {
                (Ok(stroke), Ok(strokes)) => {
                    strokes.insert(node.node.id, stroke);
                }
                (Err(fault), Ok(_)) => *strokes = Err(fault),
                (_, Err(_)) => {}
            }
        } else if let Some((stroke, under)) = last.filter(|(stroke, _)| node.node.kind == ERASE && parent == Some(*stroke)) {
            if let Some(Ok(strokes)) = held.get_mut(&under) {
                strokes.get_mut(&stroke).expect("the stroke above").areas.insert(node.node.id, node.node.alive);
            }
        } else {
            last = None;
        }
    }
    held
}

fn held_stroke(node: &TreeNode) -> Result<Held, LogFault> {
    let transform = match node.field(TRANSFORM) {
        Some(t) => decode_transform(t).map_err(|_| LogFault::Ink)?,
        None => InkTransform::IDENTITY,
    };
    let bytes = node.field(STROKE).ok_or(LogFault::Ink)?.to_vec();
    Ok(Held { alive: node.node.alive, page: node.node.parent, bytes, transform, areas: HashMap::new() })
}

/// The sets that make the page's ink `desired`, strokes oldest first, from
/// what the space holds: a new stroke is made whole; one held but dead is
/// brought back; a moved one takes its transform; an erase adds or brings
/// back an area and an undone one kills it; a stroke not wanted dies.
/// Nothing is written twice and nothing is removed.
pub fn ink_sets(space: &Space, page: Id, desired: &[StrokeRecord]) -> Result<Vec<Set>, LogFault> {
    let made = board_ink_sets(space, None, &[(page, Ok(desired))])?;
    match made.refusals[0] {
        LogFault::None => Ok(made.sets),
        fault => Err(fault),
    }
}

/// What a save of some of a board's tiles comes to.
pub struct BoardInk {
    pub sets: Vec<Set>,
    /// For each tile given, why it is left as it was, or `None` when `sets`
    /// make its ink the one asked for.
    pub refusals: Vec<LogFault>,
}

/// `ink_sets` for several tiles of a board at once: each a tile and the ink
/// it is to hold, or why that ink does not read.
///
/// One diff over all of them, because a stroke moves between tiles. Diffed
/// alone, the tile it left would kill the stroke the other tile brings in,
/// and it would land dead. So a stroke any tile here wants never dies, and
/// tiles a stroke moves between are written together or not at all: with
/// one refused, the other is left as it was too, and its stroke with it.
/// What a tile whose ink does not read was to hold nobody can say, so a tile
/// losing a stroke that no other wants is left with it.
///
/// `root` is something all of `tiles` are under or are, a page for itself and
/// all on it that holds ink, and has them read in one go. Tiles of a board are
/// read each by itself, since a board has more of them than a save has.
pub fn board_ink_sets(space: &Space, root: Option<Id>, tiles: &[(Id, Result<&[StrokeRecord], LogFault>)]) -> Result<BoardInk, LogFault> {
    let places: HashMap<Id, usize> = tiles.iter().enumerate().map(|(n, (tile, _))| (*tile, n)).collect();
    assert_eq!(places.len(), tiles.len(), "a tile given twice in one save");
    let mut refusals: Vec<LogFault> = tiles.iter().map(|(_, ink)| ink.err().unwrap_or(LogFault::None)).collect();
    let mut wanted: HashMap<Id, usize> = HashMap::new();
    let mut held: HashMap<Id, Held> = HashMap::new();
    let mut under = root.map(|root| space.tree(root, true)).transpose()?.map(|tree| held_strokes(&tree));
    for (n, (tile, ink)) in tiles.iter().enumerate() {
        let strokes = match under.as_mut() {
            Some(all) => all.remove(&Some(*tile)),
            None => held_strokes(&space.tree(*tile, true)?).remove(&Some(*tile)),
        };
        match strokes {
            Some(Ok(strokes)) => held.extend(strokes),
            Some(Err(fault)) => refusals[n] = fault,
            None => {}
        }
        for record in ink.unwrap_or_default() {
            if let Some(first) = wanted.insert(record.id, n) {
                refusals[first] = LogFault::Ink;
                refusals[n] = LogFault::Ink;
            }
        }
    }

    let mut made: Vec<Vec<Set>> = vec![Vec::new(); tiles.len()];
    for (n, (tile, ink)) in tiles.iter().enumerate() {
        for record in ink.unwrap_or_default() {
            if refusals[n] != LogFault::None {
                break;
            }
            if !held.contains_key(&record.id) && space.node(record.id)?.is_some() {
                // Held under another page: a stroke is never made twice.
                match held_strokes(&space.tree(record.id, true)?).into_values().collect::<Result<Vec<_>, _>>() {
                    Ok(elsewhere) => held.extend(elsewhere.into_iter().flatten()),
                    Err(fault) => {
                        refusals[n] = fault;
                        break;
                    }
                }
            }
            if let Err(fault) = stroke_sets(*tile, record, held.get(&record.id), &mut made[n]) {
                refusals[n] = fault;
            }
        }
    }

    // Each live stroke leaving a tile here, and the tile it goes to.
    let leaving: Vec<(Id, usize, Option<usize>)> = held
        .iter()
        .filter(|(_, h)| h.alive)
        .filter_map(|(id, h)| {
            let from = *places.get(&h.page?)?;
            let to = wanted.get(id).copied();
            (to != Some(from)).then_some((*id, from, to))
        })
        .collect();
    let unread = tiles.iter().any(|(_, ink)| ink.is_err());
    loop {
        let mut spread = false;
        for &(_, from, to) in &leaving {
            let ends = [Some(from), to];
            let stands = |n: usize| refusals[n] == LogFault::None;
            if ends.into_iter().flatten().all(stands) && (to.is_some() || !unread) {
                continue;
            }
            for n in ends.into_iter().flatten() {
                if refusals[n] == LogFault::None {
                    refusals[n] = LogFault::Moved;
                    spread = true;
                }
            }
        }
        if !spread {
            break;
        }
    }

    let mut sets: Vec<Set> = Vec::new();
    for (n, made) in made.into_iter().enumerate() {
        if refusals[n] == LogFault::None {
            sets.extend(made);
        }
    }
    let mut dying: Vec<Id> =
        leaving.iter().filter(|(_, from, to)| to.is_none() && refusals[*from] == LogFault::None).map(|(id, _, _)| *id).collect();
    dying.sort();
    sets.extend(dying.into_iter().map(|id| Set::alive(id, false)));
    Ok(BoardInk { sets, refusals })
}

/// The sets that make one stroke of `page` the record, from the stroke as
/// it is held.
fn stroke_sets(page: Id, record: &StrokeRecord, held: Option<&Held>, sets: &mut Vec<Set>) -> Result<(), LogFault> {
    record.check().map_err(|_| LogFault::Ink)?;
    let bytes = encode_stroke_alone(&bare(record));
    let areas = areas_of(record);
    let id = record.id;
    let Some(h) = held else {
        sets.push(Set::kind(id, STROKE));
        sets.push(Set::place(id, page, &[]));
        sets.push(Set::new(id, STROKE, Some(bytes)));
        if record.transform != InkTransform::IDENTITY {
            sets.push(Set::new(id, TRANSFORM, Some(encode_transform(record.transform))));
        }
        for (field, area) in areas {
            make_area(sets, id, field, area);
        }
        return Ok(());
    };
    if h.bytes != bytes {
        return Err(LogFault::Changed);
    }
    if h.page != Some(page) {
        sets.push(Set::place(id, page, &[]));
    }
    if !h.alive {
        sets.push(Set::alive(id, true));
    }
    if h.transform != record.transform {
        let value = (record.transform != InkTransform::IDENTITY).then(|| encode_transform(record.transform));
        sets.push(Set::new(id, TRANSFORM, value));
    }
    let mut kept = HashSet::new();
    for (field, area) in areas {
        let area_id = erase_id(&id, field, &area);
        kept.insert(area_id);
        match h.areas.get(&area_id) {
            None => make_area(sets, id, field, area),
            Some(false) => sets.push(Set::alive(area_id, true)),
            Some(true) => {}
        }
    }
    let mut gone: Vec<Id> = h.areas.iter().filter(|(a, live)| **live && !kept.contains(*a)).map(|(a, _)| *a).collect();
    gone.sort();
    sets.extend(gone.into_iter().map(|a| Set::alive(a, false)));
    Ok(())
}

fn make_area(sets: &mut Vec<Set>, stroke: Id, field: &'static str, area: Vec<u8>) {
    let id = erase_id(&stroke, field, &area);
    sets.push(Set::kind(id, ERASE));
    sets.push(Set::place(id, stroke, &[]));
    sets.push(Set::new(id, field, Some(area)));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::log::patch::Set;

    fn stroke(n: u8, t0: u32) -> StrokeRecord {
        let points = (0..12)
            .map(|k| InkPoint { t: t0 + k * 80, x: 1024 * (10 + k as i32 * 3), y: 1024 * (20 + n as i32), force: 30000, altitude: 20000, azimuth: 0, roll: 0 })
            .collect();
        StrokeRecord {
            id: [n; 16],
            brush: InkBrush { kind: 1, version: BRUSH_VERSION, rgba: 0x000000FF, width_um: 500, tip_sharpness: 0, pressure_sensitivity: 0, tip_flatness: 0, stabilization: 0, line: 0 },
            created_ms: 1_766_000_000_000 + i64::from(n),
            transform: InkTransform::IDENTITY,
            points,
            areas: Vec::new(),
            places: Vec::new(),
        }
    }

    fn erased(mut record: StrokeRecord, x: i32) -> StrokeRecord {
        let first = record.places.len() as u32;
        record.places.push(InkPlace { x: 1024 * x, y: 1024 * 20 });
        record.places.push(InkPlace { x: 1024 * (x + 4), y: 1024 * 22 });
        record.areas.push(InkArea { radius: 4096, first, count: 2, kind: INK_ERASE_STANDARD });
        record
    }

    fn setup() -> (Space, Id, Id) {
        let mut space = Space::open(None).unwrap();
        let (notebook, page) = (mint(), mint());
        space.commit(notebook, vec![Set::kind(notebook, "notebook"), Set::kind(page, "page"), Set::place(page, notebook, &[0x80])], 1).unwrap();
        (space, notebook, page)
    }

    fn save(space: &mut Space, notebook: Id, page: Id, ink: &[StrokeRecord]) -> usize {
        let sets = ink_sets(space, page, ink).unwrap();
        let count = sets.len();
        space.commit(notebook, sets, 0).unwrap();
        assert_eq!(page_ink(space, page).unwrap(), ink, "the page reads back as saved");
        assert!(ink_sets(space, page, ink).unwrap().is_empty(), "saving the same ink again sets nothing");
        count
    }

    #[test]
    fn every_edit_the_canvas_makes_reads_back_exactly() {
        let (mut space, notebook, page) = setup();
        let (a, b, c) = (stroke(1, 0), stroke(2, 50), stroke(3, 90));
        assert_eq!(save(&mut space, notebook, page, &[a.clone(), b.clone()]), 6);
        // A third stroke: three sets, nothing rewritten.
        assert_eq!(save(&mut space, notebook, page, &[a.clone(), b.clone(), c.clone()]), 3);
        // A pixel erase on b, then the drag goes on and replaces the area.
        let b1 = erased(b.clone(), 12);
        assert_eq!(save(&mut space, notebook, page, &[a.clone(), b1.clone(), c.clone()]), 3);
        let b2 = erased(erased(b.clone(), 12), 30);
        save(&mut space, notebook, page, &[a.clone(), b2.clone(), c.clone()]);
        // A lasso move.
        let mut a1 = a.clone();
        a1.transform = InkTransform { tx: 1024 * 40, ty: -1024 * 8, ..InkTransform::IDENTITY };
        assert_eq!(save(&mut space, notebook, page, &[a1.clone(), b2.clone(), c.clone()]), 1);
        // The object eraser takes c; undo brings it back where it was.
        assert_eq!(save(&mut space, notebook, page, &[a1.clone(), b2.clone()]), 1);
        assert_eq!(save(&mut space, notebook, page, &[a1.clone(), b2.clone(), c.clone()]), 1);
        // Undo the erases and the move: back to the first page, by alive and
        // transform alone.
        save(&mut space, notebook, page, &[a.clone(), b.clone(), c.clone()]);
        // Redo the second erase: its area comes back, not a copy.
        assert_eq!(save(&mut space, notebook, page, &[a.clone(), b2.clone(), c.clone()]), 2);
        save(&mut space, notebook, page, &[]);
    }

    #[test]
    fn a_precise_cut_is_kept_apart_from_a_standard_area_along_the_same_line() {
        let (mut space, notebook, page) = setup();
        let a = stroke(1, 0);
        let standard = erased(a.clone(), 12);
        let mut precise = erased(a.clone(), 12);
        precise.areas[0].kind = INK_ERASE_PRECISE;
        save(&mut space, notebook, page, std::slice::from_ref(&precise));
        // Undone and done again as the other kind: two objects, never one
        // read as the other.
        save(&mut space, notebook, page, std::slice::from_ref(&standard));
        assert_eq!(page_ink(&space, page).unwrap()[0].areas[0].kind, INK_ERASE_STANDARD);
        save(&mut space, notebook, page, std::slice::from_ref(&precise));
        assert_eq!(page_ink(&space, page).unwrap()[0].areas[0].kind, INK_ERASE_PRECISE);
        let mut both = erased(standard.clone(), 30);
        both.areas[1].kind = INK_ERASE_PRECISE;
        save(&mut space, notebook, page, std::slice::from_ref(&both));
    }

    #[test]
    fn a_page_reads_its_strokes_by_the_time_they_carry() {
        let (mut space, notebook, page) = setup();
        let (a, b, mut under) = (stroke(1, 0), stroke(2, 9), stroke(3, 18));
        save(&mut space, notebook, page, &[a.clone(), b.clone()]);
        // Put on the page last, and in the page's order first.
        under.created_ms = a.created_ms - 1;
        save(&mut space, notebook, page, &[under.clone(), a.clone(), b.clone()]);
        assert_eq!(page_ink(&space, page).unwrap(), [under, a, b]);
    }

    #[test]
    fn a_stroke_record_never_changes_under_its_identity() {
        let (mut space, notebook, page) = setup();
        let a = stroke(1, 0);
        save(&mut space, notebook, page, std::slice::from_ref(&a));
        let mut other = a.clone();
        other.points[3].x += 1;
        assert_eq!(ink_sets(&space, page, &[other]).err(), Some(LogFault::Changed));
        assert_eq!(ink_sets(&space, page, &[a.clone(), a.clone()]).err(), Some(LogFault::Ink));
    }

    #[test]
    fn a_stroke_moved_to_another_page_leaves_the_first() {
        let (mut space, notebook, page) = setup();
        let other = mint();
        space.commit(notebook, vec![Set::kind(other, "page"), Set::place(other, notebook, &[0xC0])], 0).unwrap();
        let a = stroke(1, 0);
        save(&mut space, notebook, page, std::slice::from_ref(&a));
        let sets = ink_sets(&space, other, std::slice::from_ref(&a)).unwrap();
        space.commit(notebook, sets, 0).unwrap();
        assert_eq!(page_ink(&space, other).unwrap(), std::slice::from_ref(&a));
        assert!(page_ink(&space, page).unwrap().is_empty());
    }

    /// A whiteboard with one board of three tiles.
    fn board() -> (Space, Id, [Id; 3]) {
        let mut space = Space::open(None).unwrap();
        let (whiteboard, board) = (mint(), mint());
        let tiles = [0, 1, 2].map(|column| tile_id(&board, column, 0));
        let mut sets = vec![Set::kind(whiteboard, "whiteboard"), Set::kind(board, "board"), Set::place(board, whiteboard, &[0x80])];
        for tile in tiles {
            sets.extend([Set::kind(tile, "tile"), Set::place(tile, board, &[])]);
        }
        space.commit(whiteboard, sets, 1).unwrap();
        (space, whiteboard, tiles)
    }

    type Asked<'a> = [(Id, Result<&'a [StrokeRecord], LogFault>)];

    /// Saves the tiles, and answers each one's refusal.
    fn save_board(space: &mut Space, whiteboard: Id, tiles: &Asked) -> Vec<LogFault> {
        let made = board_ink_sets(space, None, tiles).unwrap();
        space.commit(whiteboard, made.sets, 0).unwrap();
        made.refusals
    }

    fn moved(record: &StrokeRecord, points: i32) -> StrokeRecord {
        StrokeRecord { transform: InkTransform { tx: 1024 * points, ..InkTransform::IDENTITY }, ..record.clone() }
    }

    #[test]
    fn a_stroke_moved_to_another_tile_lives_under_it() {
        let (mut space, whiteboard, [a, b, _]) = board();
        let (s, stays, there) = (stroke(1, 0), stroke(2, 9), stroke(3, 18));
        assert_eq!(save_board(&mut space, whiteboard, &[(a, Ok(&[s.clone(), stays.clone()])), (b, Ok(std::slice::from_ref(&there)))]), [LogFault::None; 2]);
        let gone = moved(&s, 1024);
        // The tile it leaves first, then the one it leaves last.
        let made = board_ink_sets(&space, None, &[(a, Ok(std::slice::from_ref(&stays))), (b, Ok(&[gone.clone(), there.clone()]))]).unwrap();
        assert_eq!(made.refusals, [LogFault::None; 2]);
        assert_eq!(made.sets, [Set::place(s.id, b, &[]), Set::new(s.id, TRANSFORM, Some(encode_transform(gone.transform)))], "its place and its transform, and no death");
        space.commit(whiteboard, made.sets, 0).unwrap();
        assert_eq!(page_ink(&space, a).unwrap(), std::slice::from_ref(&stays));
        assert_eq!(page_ink(&space, b).unwrap(), [gone.clone(), there.clone()]);
        assert_eq!(save_board(&mut space, whiteboard, &[(b, Ok(std::slice::from_ref(&there))), (a, Ok(&[s.clone(), stays.clone()]))]), [LogFault::None; 2]);
        assert_eq!(page_ink(&space, a).unwrap(), [s, stays], "undone, it is back as it was");
        assert_eq!(page_ink(&space, b).unwrap(), [there]);
    }

    #[test]
    fn a_refused_tile_leaves_the_one_its_stroke_came_from_as_it_was() {
        let (mut space, whiteboard, [a, b, c]) = board();
        let (s, stays, there, apart) = (stroke(1, 0), stroke(2, 9), stroke(3, 18), stroke(4, 27));
        let before = [s.clone(), stays.clone()];
        save_board(&mut space, whiteboard, &[(a, Ok(&before)), (b, Ok(std::slice::from_ref(&there))), (c, Ok(std::slice::from_ref(&apart)))]);
        let gone = moved(&s, 1024);
        let mut changed = there.clone();
        changed.points[3].x += 1;
        // One refused for a stroke that is not the one held, whose move is
        // known; the third tile's erase is its own, and lands.
        let refusals = save_board(&mut space, whiteboard, &[(a, Ok(std::slice::from_ref(&stays))), (b, Ok(&[gone.clone(), changed])), (c, Ok(&[]))]);
        assert_eq!(refusals, [LogFault::Moved, LogFault::Changed, LogFault::None]);
        assert_eq!(page_ink(&space, a).unwrap(), before, "the stroke lives where it was");
        assert_eq!(page_ink(&space, b).unwrap(), std::slice::from_ref(&there));
        assert!(page_ink(&space, c).unwrap().is_empty());
        // The other way round: the tile it leaves is refused, so the one it
        // goes to waits.
        let mut changed = stays.clone();
        changed.points[3].x += 1;
        let refusals = save_board(&mut space, whiteboard, &[(a, Ok(&[changed])), (b, Ok(&[gone.clone(), there.clone()]))]);
        assert_eq!(refusals, [LogFault::Changed, LogFault::Moved]);
        assert_eq!(page_ink(&space, a).unwrap(), before);
        // The retry, with nothing wrong, lands both.
        assert_eq!(save_board(&mut space, whiteboard, &[(a, Ok(std::slice::from_ref(&stays))), (b, Ok(&[gone.clone(), there.clone()]))]), [LogFault::None; 2]);
        assert_eq!(page_ink(&space, b).unwrap(), [gone, there]);
    }

    #[test]
    fn a_tile_whose_ink_does_not_read_kills_nothing_in_the_others() {
        let (mut space, whiteboard, [a, b, c]) = board();
        let (s, stays, apart, new) = (stroke(1, 0), stroke(2, 9), stroke(3, 18), stroke(4, 27));
        let before = [s.clone(), stays.clone()];
        save_board(&mut space, whiteboard, &[(a, Ok(&before)), (c, Ok(std::slice::from_ref(&apart)))]);
        // Nobody can say whether `s` was erased or went to `b`, so `a` waits;
        // `c` only gained a stroke.
        let refusals = save_board(&mut space, whiteboard, &[(a, Ok(&[stays])), (b, Err(LogFault::Ink)), (c, Ok(&[apart.clone(), new.clone()]))]);
        assert_eq!(refusals, [LogFault::Moved, LogFault::Ink, LogFault::None]);
        assert_eq!(page_ink(&space, a).unwrap(), before);
        assert_eq!(page_ink(&space, c).unwrap(), [apart, new]);
    }

    #[test]
    fn a_refusal_reaches_every_tile_joined_to_it_by_a_stroke() {
        let (mut space, whiteboard, [a, b, c]) = board();
        let (s, t, u) = (stroke(1, 0), stroke(2, 9), stroke(3, 18));
        let was = [s.clone(), t.clone(), u.clone()];
        save_board(&mut space, whiteboard, &[(a, Ok(&was[..1])), (b, Ok(&was[1..2])), (c, Ok(&was[2..]))]);
        let mut changed = u.clone();
        changed.points[0].y += 1;
        let refusals = save_board(&mut space, whiteboard, &[(a, Ok(&[])), (b, Ok(std::slice::from_ref(&s))), (c, Ok(&[t.clone(), changed]))]);
        assert_eq!(refusals, [LogFault::Moved, LogFault::Moved, LogFault::Changed]);
        for (n, tile) in [a, b, c].into_iter().enumerate() {
            assert_eq!(page_ink(&space, tile).unwrap(), std::slice::from_ref(&was[n]));
        }
        // One stroke wanted in two tiles is no ink a board can hold.
        let twice = board_ink_sets(&space, None, &[(a, Ok(std::slice::from_ref(&s))), (b, Ok(&[s.clone(), t.clone()]))]).unwrap();
        assert_eq!(twice.refusals, [LogFault::Ink; 2]);
        assert!(twice.sets.is_empty());
    }

    #[test]
    fn strokes_moved_erased_and_brought_back_at_random_are_each_under_one_tile() {
        let (mut space, whiteboard, tiles) = board();
        let strokes: Vec<StrokeRecord> = (0..24).map(|n| stroke(n + 1, u32::from(n))).collect();
        let mut seed = 7u32;
        let mut random = |below: u32| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) % below
        };
        for round in 0..60 {
            let mut ink: [Vec<StrokeRecord>; 3] = Default::default();
            for record in &strokes {
                // A quarter of them are nowhere: erased, or not back yet.
                if let Some(tile) = ink.get_mut(random(4) as usize) {
                    tile.push(moved(record, random(3) as i32 * 1024));
                }
            }
            let asked: Vec<_> = tiles.into_iter().zip(ink.iter().map(|i| Ok(i.as_slice()))).collect();
            assert_eq!(save_board(&mut space, whiteboard, &asked), [LogFault::None; 3]);
            for (tile, wanted) in tiles.into_iter().zip(&ink) {
                assert_eq!(&page_ink(&space, tile).unwrap(), wanted, "round {round}");
            }
            assert!(board_ink_sets(&space, None, &asked).unwrap().sets.is_empty(), "saving the same ink again sets nothing");
        }
    }

    #[test]
    fn a_page_and_all_on_it_that_holds_ink_are_saved_and_read_in_one_go_as_each_is_alone() {
        let (mut space, notebook, page) = setup();
        let (note, table, row, column, bare) = (mint(), mint(), mint(), mint(), mint());
        let cell = cell_id(&row, &column);
        let mut sets = Vec::new();
        for (id, kind, under) in [(note, "layer", page), (table, "layer", page), (row, "row", table), (cell, "cell", row), (bare, "layer", page)] {
            sets.extend([Set::kind(id, kind), Set::place(id, under, &[0x80])]);
        }
        space.commit(notebook, sets, 1).unwrap();
        let places = [page, note, cell];
        let strokes: Vec<StrokeRecord> = (0..18).map(|n| stroke(n + 1, u32::from(n))).collect();
        for round in 0..40usize {
            let mut ink: [Vec<StrokeRecord>; 3] = Default::default();
            for (n, record) in strokes.iter().enumerate() {
                if let Some(place) = ink.get_mut((n * 7 + round * (n % 5 + 1)) % 4) {
                    let record = if (n + round) % 3 == 0 { erased(record.clone(), 12) } else { record.clone() };
                    place.push(moved(&record, (round % 3) as i32));
                }
            }
            let asked: Vec<_> = places.into_iter().zip(ink.iter().map(|i| Ok(i.as_slice()))).collect();
            let (alone, whole) = (board_ink_sets(&space, None, &asked).unwrap(), board_ink_sets(&space, Some(page), &asked).unwrap());
            assert_eq!((&whole.sets, &whole.refusals), (&alone.sets, &alone.refusals), "round {round}");
            space.commit(notebook, whole.sets, 0).unwrap();
            let read = inks(&space, page).unwrap();
            assert_eq!(read[0].0, page);
            for (place, wanted) in places.into_iter().zip(&ink) {
                let found = read.iter().find(|(id, _)| *id == place).map(|(_, strokes)| strokes.as_slice()).unwrap_or_default();
                assert_eq!(found, wanted, "round {round}");
                assert_eq!(&page_ink(&space, place).unwrap(), wanted, "round {round}");
            }
            assert!(read.iter().all(|(id, _)| places.contains(id)));
        }
        // A page in the trash reads as it did, without what was deleted first.
        save(&mut space, notebook, note, &strokes[..1]);
        save(&mut space, notebook, cell, &strokes[1..2]);
        space.commit(notebook, vec![Set::alive(row, false)], 0).unwrap();
        let before = inks(&space, page).unwrap();
        assert!(before.iter().any(|(id, _)| *id == note) && !before.iter().any(|(id, _)| *id == cell));
        space.commit(notebook, vec![Set::alive(page, false)], 0).unwrap();
        assert_eq!(inks(&space, page).unwrap(), before);
        // Of a table, its cells.
        space.commit(notebook, vec![Set::alive(page, true), Set::alive(row, true)], 0).unwrap();
        assert_eq!(inks(&space, table).unwrap(), [(table, vec![]), (cell, vec![strokes[1].clone()])]);
    }

    #[test]
    fn a_tile_is_named_by_its_board_and_its_cell() {
        let board: Id = std::array::from_fn(|n| n as u8);
        // Fixed for good: a build that derived another would lose the tile.
        assert_eq!(hex(&tile_id(&board, 0, 0)), "2dd48c96a33bfa8e0f23509997572c88");
        assert_eq!(hex(&tile_id(&board, -64, 63)), "960eea060c34027615aa59720d2657b8");
        assert_ne!(tile_id(&board, 1, 0), tile_id(&board, 0, 1));
        assert_ne!(tile_id(&[9; 16], 0, 0), tile_id(&board, 0, 0));
        assert_ne!(cell_id(&[1; 16], &[2; 16]), cell_id(&[2; 16], &[1; 16]));
        assert_eq!(hex(&cell_id(&[1; 16], &[2; 16])), "c7ae189099fd02238527c725056b2461");
        assert_eq!(hex(&ply_id(&[1; 16])), "30240c9d3620579af248948ee1a5a57d");
    }

    fn hex(id: &Id) -> String {
        id.iter().map(|b| format!("{b:02x}")).collect()
    }

    #[test]
    fn a_dead_page_reads_the_ink_that_was_live_on_it() {
        let (mut space, notebook, page) = setup();
        let (a, b, c) = (stroke(1, 0), erased(stroke(2, 50), 14), erased(stroke(3, 90), 18));
        save(&mut space, notebook, page, &[a.clone(), b.clone(), c]);
        // The last stroke is deleted before the page is, areas and all.
        save(&mut space, notebook, page, &[a.clone(), b.clone()]);
        space.commit(notebook, vec![Set::alive(page, false)], 2).unwrap();
        assert_eq!(page_ink(&space, page).unwrap(), vec![a.clone(), b.clone()]);
        save(&mut space, notebook, page, &[b.clone()]);
        space.commit(notebook, vec![Set::alive(page, true)], 3).unwrap();
        assert_eq!(page_ink(&space, page).unwrap(), vec![b]);
    }

    #[test]
    fn two_devices_erasing_one_stroke_at_once_keep_both_areas() {
        let (mut a, notebook, page) = setup();
        let mut b = Space::open(None).unwrap();
        let s = stroke(1, 0);
        save(&mut a, notebook, page, std::slice::from_ref(&s));
        b.ingest_pack(&a.seal(notebook, 1, 2).unwrap()).unwrap();
        let from_a = erased(s.clone(), 12);
        let from_b = erased(s.clone(), 40);
        a.commit(notebook, ink_sets(&a, page, &[from_a]).unwrap(), 0).unwrap();
        b.commit(notebook, ink_sets(&b, page, &[from_b]).unwrap(), 0).unwrap();
        a.ingest_pack(&b.seal(notebook, 1, 1).unwrap()).unwrap();
        b.ingest_pack(&a.seal(notebook, 3, 1).unwrap()).unwrap();
        let ink = page_ink(&a, page).unwrap();
        assert_eq!(ink, page_ink(&b, page).unwrap());
        assert_eq!(ink[0].areas.len(), 2, "neither erase is lost");
    }
}
