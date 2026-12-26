//! The space across the C boundary (`include/tubercore.h`). A space is used
//! from one thread at a time; the Swift side holds it inside an actor.

use super::codec::*;
use super::ink;
use super::patch::Set;
use super::position;
use super::space::{SCHEMA_VERSION, Space, TreeNode};
use crate::record::decode_page;
use std::ffi::{CStr, c_char};
use std::path::Path;

/// Bytes Rust made and owns until `tn_bytes_free`.
#[repr(C)]
pub struct TNBytes {
    pub bytes: *mut u8,
    pub count: usize,
}

impl TNBytes {
    fn of(bytes: Vec<u8>) -> TNBytes {
        let boxed = bytes.into_boxed_slice();
        let count = boxed.len();
        TNBytes { bytes: Box::into_raw(boxed) as *mut u8, count }
    }

    fn none() -> TNBytes {
        TNBytes { bytes: std::ptr::null_mut(), count: 0 }
    }
}

/// Sets gathered for one commit.
pub struct TNSets {
    sets: Vec<Set>,
}

unsafe fn id_at(id: *const u8) -> Id {
    assert!(!id.is_null(), "an identity is null");
    unsafe { std::slice::from_raw_parts(id, 16) }.try_into().expect("sixteen bytes")
}

unsafe fn bytes_at<'a>(bytes: *const u8, count: usize) -> &'a [u8] {
    if count == 0 {
        return &[];
    }
    assert!(!bytes.is_null(), "{count} bytes behind null");
    unsafe { std::slice::from_raw_parts(bytes, count) }
}

unsafe fn text_at<'a>(text: *const c_char) -> &'a str {
    assert!(!text.is_null(), "a name is null");
    unsafe { CStr::from_ptr(text) }.to_str().expect("a name is UTF-8")
}

unsafe fn report(fault: *mut LogFault, value: LogFault) {
    assert!(!fault.is_null(), "the fault out is null");
    unsafe { *fault = value };
}

unsafe fn space_ref<'a>(space: *const Space) -> &'a Space {
    assert!(!space.is_null(), "space is null");
    unsafe { &*space }
}

unsafe fn space_mut<'a>(space: *mut Space) -> &'a mut Space {
    assert!(!space.is_null(), "space is null");
    unsafe { &mut *space }
}

/// The space at `path`, made if there is none; a null path holds one in
/// memory. Null, with `fault` saying why, when it cannot be opened.
///
/// # Safety
/// `path` is null or a NUL-terminated path; `fault` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_open(path: *const c_char, fault: *mut LogFault) -> *mut Space {
    let path = if path.is_null() { None } else { Some(Path::new(unsafe { text_at(path) })) };
    match Space::open(path) {
        Ok(space) => {
            unsafe { report(fault, LogFault::None) };
            Box::into_raw(Box::new(space))
        }
        Err(error) => {
            unsafe { report(fault, error) };
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `space` came from `tn_space_open` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_free(space: *mut Space) {
    assert!(!space.is_null(), "freeing a null space");
    drop(unsafe { Box::from_raw(space) });
}

/// # Safety
/// `out` has room for sixteen bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_root(space: *const Space, out: *mut u8) {
    let root = unsafe { space_ref(space) }.root();
    unsafe { std::ptr::copy_nonoverlapping(root.as_ptr(), out, 16) };
}

/// # Safety
/// `out` has room for sixteen bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_writer(space: *const Space, out: *mut u8) {
    let writer = unsafe { space_ref(space) }.writer();
    unsafe { std::ptr::copy_nonoverlapping(writer.as_ptr(), out, 16) };
}

/// Sixteen fresh random bytes: a new identity.
///
/// # Safety
/// `out` has room for sixteen bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_mint(out: *mut u8) {
    let id = mint();
    unsafe { std::ptr::copy_nonoverlapping(id.as_ptr(), out, 16) };
}

/// The identity of `board`'s tile in the cell at `column` and `row`.
///
/// # Safety
/// `board` is sixteen bytes; `out` has room for sixteen.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_tile_id(board: *const u8, column: i32, row: i32, out: *mut u8) {
    let id = ink::tile_id(&unsafe { id_at(board) }, column, row);
    unsafe { std::ptr::copy_nonoverlapping(id.as_ptr(), out, 16) };
}

/// The identity of the cell of a table at `row` and `column`.
///
/// # Safety
/// `row` and `column` are sixteen bytes each; `out` has room for sixteen.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_cell_id(row: *const u8, column: *const u8, out: *mut u8) {
    let id = ink::cell_id(&unsafe { id_at(row) }, &unsafe { id_at(column) });
    unsafe { std::ptr::copy_nonoverlapping(id.as_ptr(), out, 16) };
}

/// The identity of `page`'s own ply.
///
/// # Safety
/// `page` is sixteen bytes; `out` has room for sixteen.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_ply_id(page: *const u8, out: *mut u8) {
    let id = ink::ply_id(&unsafe { id_at(page) });
    unsafe { std::ptr::copy_nonoverlapping(id.as_ptr(), out, 16) };
}

#[unsafe(no_mangle)]
pub extern "C" fn tn_sets_new() -> *mut TNSets {
    Box::into_raw(Box::new(TNSets { sets: Vec::new() }))
}

/// # Safety
/// `sets` came from `tn_sets_new` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_sets_free(sets: *mut TNSets) {
    assert!(!sets.is_null(), "freeing null sets");
    drop(unsafe { Box::from_raw(sets) });
}

/// # Safety
/// `sets` is live, `object` is sixteen bytes, `field` NUL-terminated
/// UTF-8, and `value` `count` bytes when `present`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_sets_add(sets: *mut TNSets, object: *const u8, field: *const c_char, value: *const u8, count: usize, present: bool) {
    assert!(!sets.is_null(), "sets is null");
    let value = present.then(|| unsafe { bytes_at(value, count) }.to_vec());
    let set = Set::new(unsafe { id_at(object) }, unsafe { text_at(field) }, value);
    unsafe { &mut *sets }.sets.push(set);
}

/// Adds the sets that make `page`'s ink the engine page `ink` (record.rs
/// `encode_page`).
///
/// # Safety
/// The pointers are live; `ink` is `count` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_sets_put_ink(sets: *mut TNSets, space: *const Space, page: *const u8, ink: *const u8, count: usize) -> LogFault {
    assert!(!sets.is_null(), "sets is null");
    let records = match decode_page(unsafe { bytes_at(ink, count) }) {
        Ok(records) => records,
        Err(_) => return LogFault::Ink,
    };
    match ink::ink_sets(unsafe { space_ref(space) }, unsafe { id_at(page) }, &records) {
        Ok(more) => {
            unsafe { &mut *sets }.sets.extend(more);
            LogFault::None
        }
        Err(error) => error,
    }
}

/// Adds the sets that make the ink of each of a board's `count` tiles the
/// engine page given for it, in one diff over all of them
/// (`ink::board_ink_sets`). `refusals[i]` says why tile `i` is left as it
/// was, or `None`; the fault answered is the space's own, and adds nothing.
/// `root`, null for a board's tiles, is what all of them are under or are.
///
/// # Safety
/// The pointers are live, but for a null `root`; `tiles` is `16 * count` bytes, `lengths` and
/// `refusals` `count` entries, and `ink` as many bytes as `lengths` add to.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_sets_put_board_ink(
    sets: *mut TNSets, space: *const Space, root: *const u8, tiles: *const u8, ink: *const u8, lengths: *const usize, count: usize,
    refusals: *mut LogFault,
) -> LogFault {
    assert!(!sets.is_null(), "sets is null");
    if count == 0 {
        return LogFault::None;
    }
    assert!(!lengths.is_null() && !refusals.is_null(), "{count} tiles behind null");
    let lengths = unsafe { std::slice::from_raw_parts(lengths, count) };
    let mut left = unsafe { bytes_at(ink, lengths.iter().sum()) };
    let mut pages = Vec::with_capacity(count);
    for length in lengths {
        let (page, rest) = left.split_at(*length);
        pages.push(decode_page(page).map_err(|_| LogFault::Ink));
        left = rest;
    }
    let tiles: Vec<_> = unsafe { bytes_at(tiles, count * 16) }
        .chunks(16)
        .zip(&pages)
        .map(|(tile, page)| (tile.try_into().expect("sixteen bytes"), page.as_deref().map_err(|fault| *fault)))
        .collect();
    let root = (!root.is_null()).then(|| unsafe { id_at(root) });
    match ink::board_ink_sets(unsafe { space_ref(space) }, root, &tiles) {
        Ok(made) => {
            unsafe { &mut *sets }.sets.extend(made.sets);
            unsafe { std::slice::from_raw_parts_mut(refusals, count) }.copy_from_slice(&made.refusals);
            LogFault::None
        }
        Err(error) => error,
    }
}

/// Adds the `place` sets that list `parent`'s children in the order of
/// `ids`, `count` sixteen-byte identities, new ones included: as few as
/// the order allows.
///
/// # Safety
/// The pointers are live; `ids` is `16 * count` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_sets_reorder(sets: *mut TNSets, space: *const Space, parent: *const u8, ids: *const u8, count: usize) -> LogFault {
    assert!(!sets.is_null(), "sets is null");
    let parent = unsafe { id_at(parent) };
    let desired: Vec<Id> = unsafe { bytes_at(ids, count * 16) }.chunks(16).map(|c| c.try_into().expect("sixteen bytes")).collect();
    let current = match unsafe { space_ref(space) }.positions(parent) {
        Ok(current) => current,
        Err(error) => return error,
    };
    let moves = position::reorder(&current, &desired);
    let sets = unsafe { &mut *sets };
    sets.sets.extend(moves.into_iter().map(|(id, p)| Set::place(id, parent, &p)));
    LogFault::None
}

/// Commits the sets gathered, and empties them. Answers the patch's
/// number, or 0 when there was nothing to commit or the commit failed.
///
/// # Safety
/// The pointers are live; `scope` is sixteen bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_commit(space: *mut Space, scope: *const u8, sets: *mut TNSets, time_ms: u64, fault: *mut LogFault) -> u64 {
    assert!(!sets.is_null(), "sets is null");
    let gathered = std::mem::take(&mut unsafe { &mut *sets }.sets);
    match unsafe { space_mut(space) }.commit(unsafe { id_at(scope) }, gathered, time_ms) {
        Ok(number) => {
            unsafe { report(fault, LogFault::None) };
            number.unwrap_or(0)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            0
        }
    }
}

/// `page`'s live ink as an engine page (record.rs `encode_page`).
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_ink(space: *const Space, page: *const u8, fault: *mut LogFault) -> TNBytes {
    match ink::page_ink(unsafe { space_ref(space) }, unsafe { id_at(page) }) {
        Ok(records) => {
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(crate::record::encode_page(&records))
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

/// The live ink of `root` and of everything under it that has any
/// (`ink::inks`):
///
/// ```text
/// varint count, then each: [16] id, varint+bytes an engine page
/// ```
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_inks(space: *const Space, root: *const u8, fault: *mut LogFault) -> TNBytes {
    match ink::inks(unsafe { space_ref(space) }, unsafe { id_at(root) }) {
        Ok(inks) => {
            let mut out = Vec::new();
            put_varint(&mut out, inks.len() as u64);
            for (id, records) in &inks {
                out.extend_from_slice(id);
                put_bytes(&mut out, &crate::record::encode_page(records));
            }
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(out)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

/// `root` and everything under it to `depth` levels, depth first:
///
/// ```text
/// varint count, then each node:
///   [16] id, [16] scope, u8 has parent, [16] parent if it has
///   varint depth, u8 alive, varint+bytes kind, varint+bytes position
///   varint field count, then each: varint+bytes name, varint+bytes value
/// ```
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_tree(space: *const Space, root: *const u8, dead: bool, depth: u32, fault: *mut LogFault) -> TNBytes {
    unsafe { nodes_bytes(space_ref(space).tree_to(id_at(root), dead, depth), fault) }
}

/// Every living object of `kind` that has a place under a child of `root`, in
/// the bytes a tree is given in.
///
/// # Safety
/// The pointers are live, and `kind` is NUL-terminated UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_placed_below(space: *const Space, root: *const u8, kind: *const c_char, fault: *mut LogFault) -> TNBytes {
    unsafe { nodes_bytes(space_ref(space).placed_below(id_at(root), text_at(kind)), fault) }
}

/// Those of `count` objects, 16 bytes each at `objects`, that are living, each
/// with `field` alone, in the same bytes.
///
/// # Safety
/// The pointers are live, `objects` holds `16 * count` bytes, and `field` is
/// NUL-terminated UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_living(space: *const Space, objects: *const u8, count: usize, field: *const c_char, fault: *mut LogFault) -> TNBytes {
    unsafe {
        let named: Vec<Id> = (0..count).map(|n| id_at(objects.add(16 * n))).collect();
        nodes_bytes(space_ref(space).living(&named, text_at(field)), fault)
    }
}

unsafe fn nodes_bytes(nodes: Result<Vec<TreeNode>, LogFault>, fault: *mut LogFault) -> TNBytes {
    match nodes {
        Ok(tree) => {
            let mut out = Vec::new();
            put_varint(&mut out, tree.len() as u64);
            for node in tree {
                out.extend_from_slice(&node.node.id);
                out.extend_from_slice(&node.node.scope);
                match node.node.parent {
                    Some(parent) => {
                        out.push(1);
                        out.extend_from_slice(&parent);
                    }
                    None => out.push(0),
                }
                put_varint(&mut out, u64::from(node.depth));
                out.push(u8::from(node.node.alive));
                put_bytes(&mut out, node.node.kind.as_bytes());
                put_bytes(&mut out, &node.node.position);
                put_varint(&mut out, node.fields.len() as u64);
                for (name, value) in node.fields {
                    put_bytes(&mut out, name.as_bytes());
                    put_bytes(&mut out, &value);
                }
            }
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(out)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

fn found_bytes(result: Result<Option<Vec<u8>>, LogFault>, found: *mut bool, fault: *mut LogFault) -> TNBytes {
    assert!(!found.is_null(), "the found out is null");
    match result {
        Ok(Some(bytes)) => unsafe {
            *found = true;
            report(fault, LogFault::None);
            TNBytes::of(bytes)
        },
        Ok(None) => unsafe {
            *found = false;
            report(fault, LogFault::None);
            TNBytes::none()
        },
        Err(error) => unsafe {
            *found = false;
            report(fault, error);
            TNBytes::none()
        },
    }
}

/// # Safety
/// The pointers are live; `field` is NUL-terminated UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_field(space: *const Space, object: *const u8, field: *const c_char, found: *mut bool, fault: *mut LogFault) -> TNBytes {
    found_bytes(unsafe { space_ref(space) }.field(unsafe { id_at(object) }, unsafe { text_at(field) }), found, fault)
}

/// # Safety
/// The pointers are live; `key` is NUL-terminated UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_local(space: *const Space, key: *const c_char, found: *mut bool, fault: *mut LogFault) -> TNBytes {
    found_bytes(unsafe { space_ref(space) }.local(unsafe { text_at(key) }), found, fault)
}

/// # Safety
/// The pointers are live; `key` is NUL-terminated UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_set_local(space: *mut Space, key: *const c_char, value: *const u8, count: usize) -> LogFault {
    match unsafe { space_mut(space) }.set_local(unsafe { text_at(key) }, unsafe { bytes_at(value, count) }) {
        Ok(()) => LogFault::None,
        Err(error) => error,
    }
}

/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_put_blob(space: *mut Space, id: *const u8, bytes: *const u8, count: usize) -> LogFault {
    match unsafe { space_mut(space) }.put_blob(unsafe { id_at(id) }, unsafe { bytes_at(bytes, count) }) {
        Ok(()) => LogFault::None,
        Err(error) => error,
    }
}

/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_blob(space: *const Space, id: *const u8, found: *mut bool, fault: *mut LogFault) -> TNBytes {
    found_bytes(unsafe { space_ref(space) }.blob(unsafe { id_at(id) }), found, fault)
}

/// This writer's patches `first ..< first + count` in `scope`, as a pack.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_seal(space: *const Space, scope: *const u8, first: u64, count: u64, fault: *mut LogFault) -> TNBytes {
    match unsafe { space_ref(space) }.seal(unsafe { id_at(scope) }, first, count) {
        Ok(pack) => {
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(pack)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

/// A pack, all of it or none. Answers how many of its patches were new.
///
/// # Safety
/// The pointers are live; `pack` is `count` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_ingest(space: *mut Space, pack: *const u8, count: usize, fault: *mut LogFault) -> usize {
    match unsafe { space_mut(space) }.ingest_pack(unsafe { bytes_at(pack, count) }) {
        Ok(new) => {
            unsafe { report(fault, LogFault::None) };
            new
        }
        Err(error) => {
            unsafe { report(fault, error) };
            0
        }
    }
}

/// A pack held, one this device sealed or one that came in, as the bytes it
/// travels as.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_relay(space: *const Space, scope: *const u8, writer: *const u8, first: u64, fault: *mut LogFault) -> TNBytes {
    match unsafe { space_ref(space) }.relay(unsafe { id_at(scope) }, unsafe { id_at(writer) }, first) {
        Ok(pack) => {
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(pack)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

/// Several packs end to end, `lengths[i]` bytes each: every patch in all of
/// them or none. Answers how many were new.
///
/// # Safety
/// The pointers are live; `packs` holds the sum of `count` lengths.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_ingest_all(space: *mut Space, packs: *const u8, lengths: *const usize, count: usize, fault: *mut LogFault) -> usize {
    let lengths = if count == 0 {
        &[]
    } else {
        assert!(!lengths.is_null(), "{count} lengths behind null");
        unsafe { std::slice::from_raw_parts(lengths, count) }
    };
    let bytes = unsafe { bytes_at(packs, lengths.iter().sum()) };
    let mut at = 0;
    let packs: Vec<&[u8]> = lengths
        .iter()
        .map(|length| {
            at += length;
            &bytes[at - length..at]
        })
        .collect();
    match unsafe { space_mut(space) }.ingest_packs(&packs) {
        Ok(new) => {
            unsafe { report(fault, LogFault::None) };
            new
        }
        Err(error) => {
            unsafe { report(fault, error) };
            0
        }
    }
}

/// The packs held of `scope`: for each, its writer's sixteen bytes, its
/// first patch's number and how many it has, eight little-endian bytes each.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_packs(space: *const Space, scope: *const u8, fault: *mut LogFault) -> TNBytes {
    match unsafe { space_ref(space) }.packs(unsafe { id_at(scope) }) {
        Ok(packs) => {
            let mut out = Vec::with_capacity(packs.len() * 32);
            for (writer, first, count) in packs {
                out.extend_from_slice(&writer);
                out.extend_from_slice(&first.to_le_bytes());
                out.extend_from_slice(&count.to_le_bytes());
            }
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(out)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

/// Seals what this device wrote in `scope` and never sealed, in packs of
/// about `limit` bytes.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_seal_pending(space: *mut Space, scope: *const u8, limit: usize) -> LogFault {
    fault_of(unsafe { space_mut(space) }.seal_pending(unsafe { id_at(scope) }, limit))
}

/// The last `least` or more small packs of this device's in `scope` as few.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_repack(space: *mut Space, scope: *const u8, least: usize, limit: usize) -> LogFault {
    fault_of(unsafe { space_mut(space) }.repack(unsafe { id_at(scope) }, least, limit).map(|_| ()))
}

/// Gives this device a writer of its own.
///
/// # Safety
/// The pointer is live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_renew_writer(space: *mut Space) -> LogFault {
    fault_of(unsafe { space_mut(space) }.renew_writer().map(|_| ()))
}

/// Makes this library part of the one whose root is `root`.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_join(space: *mut Space, root: *const u8, time_ms: u64) -> LogFault {
    fault_of(unsafe { space_mut(space) }.join(unsafe { id_at(root) }, time_ms))
}

/// The version of the space this build writes, which is also the newest it
/// can read patches of.
#[unsafe(no_mangle)]
pub extern "C" fn tn_space_schema() -> i64 {
    SCHEMA_VERSION
}

/// The library's live objects nothing in its tree leads to, sixteen bytes
/// each.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_strays(space: *const Space, fault: *mut LogFault) -> TNBytes {
    match unsafe { space_ref(space) }.strays() {
        Ok(ids) => {
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(ids.concat())
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

fn fault_of(result: Result<(), LogFault>) -> LogFault {
    result.err().unwrap_or(LogFault::None)
}

/// What the space holds in `scope`: for each writer, sixteen bytes and its
/// last patch number as eight little-endian bytes.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_version(space: *const Space, scope: *const u8, fault: *mut LogFault) -> TNBytes {
    match unsafe { space_ref(space) }.version(unsafe { id_at(scope) }) {
        Ok(version) => {
            let mut out = Vec::with_capacity(version.len() * 24);
            for (writer, number) in version {
                out.extend_from_slice(&writer);
                out.extend_from_slice(&number.to_le_bytes());
            }
            unsafe { report(fault, LogFault::None) };
            TNBytes::of(out)
        }
        Err(error) => {
            unsafe { report(fault, error) };
            TNBytes::none()
        }
    }
}

/// When the last patch in `scope` was written, in milliseconds since 1970,
/// or 0 if there is none, with its mark (`Space::last_save`) at `mark`.
///
/// # Safety
/// The pointers are live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_last_save(space: *const Space, scope: *const u8, mark: *mut u64, fault: *mut LogFault) -> u64 {
    match unsafe { space_ref(space) }.last_save(unsafe { id_at(scope) }) {
        Ok(save) => {
            let (time, its_mark) = save.unwrap_or((0, 0));
            unsafe {
                *mark = its_mark;
                report(fault, LogFault::None);
            }
            time
        }
        Err(error) => {
            unsafe { report(fault, error) };
            0
        }
    }
}

/// Every patch in each of `count` scopes, their identities end to end, and
/// all they won, gone from this space in one transaction.
///
/// # Safety
/// The pointers are live, and `scopes` has sixteen bytes for each.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_space_drop(space: *mut Space, scopes: *const u8, count: usize) -> LogFault {
    let scopes: Vec<Id> = (0..count).map(|n| unsafe { id_at(scopes.add(n * 16)) }).collect();
    match unsafe { space_mut(space) }.drop_scopes(&scopes) {
        Ok(()) => LogFault::None,
        Err(error) => error,
    }
}

/// # Safety
/// `bytes` came from this library and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tn_bytes_free(bytes: TNBytes) {
    if bytes.bytes.is_null() {
        return;
    }
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(bytes.bytes, bytes.count)) });
}
