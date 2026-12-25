//! A patch: one writer's sets in one scope, under one number and clock.

use super::codec::*;
use std::cmp::Ordering;
use std::collections::HashMap;
use std::ops::Range;

pub const PATCH_VERSION: u8 = 1;
/// The longest field name, and the longest kind.
pub const MAX_NAME: usize = 64;

/// The core's own fields (Docs/Format.md, *Objects and fields*).
pub const KIND: &str = "kind";
pub const PLACE: &str = "place";
pub const ALIVE: &str = "alive";

/// One set: an object's field takes a value, or none.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Set {
    pub object: Id,
    pub field: String,
    pub value: Option<Vec<u8>>,
}

impl Set {
    pub fn new(object: Id, field: &str, value: Option<Vec<u8>>) -> Set {
        Set { object, field: field.to_owned(), value }
    }

    pub fn kind(object: Id, kind: &str) -> Set {
        Set::new(object, KIND, Some(kind.as_bytes().to_vec()))
    }

    pub fn place(object: Id, parent: Id, position: &[u8]) -> Set {
        let mut value = parent.to_vec();
        value.extend_from_slice(position);
        Set::new(object, PLACE, Some(value))
    }

    pub fn alive(object: Id, alive: bool) -> Set {
        Set::new(object, ALIVE, Some(vec![u8::from(alive)]))
    }
}

/// Where a set's value sits: last writer wins, by this.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Stamp {
    pub clock: u64,
    pub writer: Id,
    pub index: u32,
}

impl Ord for Stamp {
    fn cmp(&self, other: &Stamp) -> Ordering {
        (self.clock, self.writer, self.index).cmp(&(other.clock, other.writer, other.index))
    }
}

impl PartialOrd for Stamp {
    fn partial_cmp(&self, other: &Stamp) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

/// Whether a set stamped `new` with `new_value` takes the field from one
/// stamped `old` with `old_value`. An exact tie, which only two devices
/// running as one writer can make, goes to the greater value, so even that
/// converges.
pub fn wins(new: Stamp, new_value: Option<&[u8]>, old: Stamp, old_value: Option<&[u8]>) -> bool {
    match new.cmp(&old) {
        Ordering::Greater => true,
        Ordering::Less => false,
        Ordering::Equal => new_value > old_value,
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Patch {
    pub scope: Id,
    pub writer: Id,
    /// From 1, per writer per scope, with no gaps.
    pub number: u64,
    /// Lamport: one more than the greatest the writer had seen.
    pub clock: u64,
    /// Milliseconds since 1970. Shown, never compared.
    pub time_ms: u64,
    pub sets: Vec<Set>,
}

/// A patch's header and its sets, with each value as its range in the
/// patch's bytes: what the space keeps instead of a second copy.
#[derive(Clone, Debug)]
pub struct Spans {
    pub scope: Id,
    pub writer: Id,
    pub number: u64,
    pub clock: u64,
    pub time_ms: u64,
    pub sets: Vec<SetSpan>,
}

#[derive(Clone, Debug)]
pub struct SetSpan {
    pub object: Id,
    pub field: String,
    pub value: Option<Range<usize>>,
}

impl Spans {
    pub fn stamp(&self, index: usize) -> Stamp {
        Stamp { clock: self.clock, writer: self.writer, index: index as u32 }
    }
}

impl Patch {
    /// The patch's bytes. Objects and names are tabled in the order they
    /// first appear, so the same patch always encodes the same way.
    pub fn encode(&self) -> Vec<u8> {
        let mut objects: Vec<Id> = Vec::new();
        let mut object_index: HashMap<Id, usize> = HashMap::new();
        let mut names: Vec<&str> = Vec::new();
        let mut name_index: HashMap<&str, usize> = HashMap::new();
        for set in &self.sets {
            object_index.entry(set.object).or_insert_with(|| {
                objects.push(set.object);
                objects.len() - 1
            });
            name_index.entry(set.field.as_str()).or_insert_with(|| {
                names.push(set.field.as_str());
                names.len() - 1
            });
        }
        let values: usize = self.sets.iter().map(|s| s.value.as_ref().map_or(0, Vec::len) + 4).sum();
        let mut out = Vec::with_capacity(64 + objects.len() * 16 + values);
        out.push(PATCH_VERSION);
        out.extend_from_slice(&self.scope);
        out.extend_from_slice(&self.writer);
        put_varint(&mut out, self.number);
        put_varint(&mut out, self.clock);
        put_varint(&mut out, self.time_ms);
        put_varint(&mut out, objects.len() as u64);
        for object in &objects {
            out.extend_from_slice(object);
        }
        put_varint(&mut out, names.len() as u64);
        for name in &names {
            put_bytes(&mut out, name.as_bytes());
        }
        put_varint(&mut out, self.sets.len() as u64);
        for set in &self.sets {
            put_varint(&mut out, object_index[&set.object] as u64);
            put_varint(&mut out, name_index[set.field.as_str()] as u64);
            match &set.value {
                None => out.push(0),
                Some(value) => {
                    out.push(1);
                    put_bytes(&mut out, value);
                }
            }
        }
        out
    }

    pub fn decode(bytes: &[u8]) -> Result<Patch, LogFault> {
        let spans = decode_spans(bytes)?;
        Ok(Patch {
            scope: spans.scope,
            writer: spans.writer,
            number: spans.number,
            clock: spans.clock,
            time_ms: spans.time_ms,
            sets: spans
                .sets
                .into_iter()
                .map(|s| Set { object: s.object, field: s.field, value: s.value.map(|r| bytes[r].to_vec()) })
                .collect(),
        })
    }
}

/// A patch's header and sets, every core field checked, or why not.
pub fn decode_spans(bytes: &[u8]) -> Result<Spans, LogFault> {
    let mut reader = Reader::new(bytes);
    if reader.byte()? != PATCH_VERSION {
        return Err(LogFault::Version);
    }
    let scope = reader.id()?;
    let writer = reader.id()?;
    let number = reader.varint()?;
    let clock = reader.varint()?;
    let time_ms = reader.varint()?;
    if number == 0 || clock == 0 {
        return Err(LogFault::Numbering);
    }
    let object_count = reader.count(16)?;
    let mut objects = Vec::with_capacity(object_count);
    let mut seen = std::collections::HashSet::with_capacity(object_count);
    for _ in 0..object_count {
        let object = reader.id()?;
        if !seen.insert(object) {
            return Err(LogFault::Table);
        }
        objects.push(object);
    }
    let name_count = reader.count(1)?;
    let mut names: Vec<String> = Vec::with_capacity(name_count);
    for _ in 0..name_count {
        let span = reader.span()?;
        let name = std::str::from_utf8(&bytes[span]).map_err(|_| LogFault::Field)?;
        if name.is_empty() || name.len() > MAX_NAME {
            return Err(LogFault::Field);
        }
        if names.iter().any(|n| n == name) {
            return Err(LogFault::Table);
        }
        names.push(name.to_owned());
    }
    let set_count = reader.count(3)?;
    let mut sets = Vec::with_capacity(set_count);
    for _ in 0..set_count {
        let object = *objects.get(reader.varint()? as usize).ok_or(LogFault::Table)?;
        let field = names.get(reader.varint()? as usize).ok_or(LogFault::Table)?.clone();
        let value = match reader.byte()? {
            0 => None,
            1 => Some(reader.span()?),
            _ => return Err(LogFault::Field),
        };
        check_core(&field, value.as_ref().map(|r| &bytes[r.clone()]), object)?;
        sets.push(SetSpan { object, field, value });
    }
    reader.end()?;
    Ok(Spans { scope, writer, number, clock, time_ms, sets })
}

/// The core's own fields hold only what the merge can read.
fn check_core(field: &str, value: Option<&[u8]>, object: Id) -> Result<(), LogFault> {
    let Some(value) = value else { return Ok(()) };
    let good = match field {
        KIND => !value.is_empty() && value.len() <= MAX_NAME && std::str::from_utf8(value).is_ok(),
        PLACE => value.len() >= 16 && value[..16] != object && (value.len() == 16 || value.last() != Some(&0)),
        ALIVE => value == [0] || value == [1],
        _ => true,
    };
    if good { Ok(()) } else { Err(LogFault::Field) }
}

#[cfg(test)]
mod tests {
    use super::*;

    pub fn sample() -> Patch {
        let (a, b) = ([1u8; 16], [2u8; 16]);
        Patch {
            scope: [9; 16],
            writer: [7; 16],
            number: 3,
            clock: 41,
            time_ms: 1_766_000_000_000,
            sets: vec![
                Set::kind(a, "page"),
                Set::place(a, b, &[0x80]),
                Set::new(a, "page", Some(br#"{"width":612}"#.to_vec())),
                Set::alive(b, false),
                Set::new(b, "title", None),
            ],
        }
    }

    #[test]
    fn a_patch_round_trips_and_encodes_one_way() {
        let patch = sample();
        let bytes = patch.encode();
        assert_eq!(Patch::decode(&bytes), Ok(patch.clone()));
        assert_eq!(Patch::decode(&bytes).unwrap().encode(), bytes);
    }

    #[test]
    fn every_truncation_and_trailing_byte_is_refused() {
        let bytes = sample().encode();
        for end in 0..bytes.len() {
            assert!(Patch::decode(&bytes[..end]).is_err(), "{end} bytes read");
        }
        let mut longer = bytes.clone();
        longer.push(0);
        assert_eq!(Patch::decode(&longer), Err(LogFault::Trailing));
    }

    #[test]
    fn the_core_fields_refuse_what_the_merge_cannot_read() {
        let object = [1u8; 16];
        let refused = [
            Set::new(object, KIND, Some(vec![])),
            Set::new(object, KIND, Some(vec![0xFF])),
            Set::new(object, PLACE, Some(vec![2; 15])),
            Set::place(object, [2; 16], &[0x40, 0x00]),
            Set::place(object, object, &[0x40]),
            Set::new(object, ALIVE, Some(vec![2])),
            Set::new(object, ALIVE, Some(vec![1, 1])),
            Set::new(object, &"n".repeat(65), None),
        ];
        for set in refused {
            let mut patch = sample();
            patch.sets = vec![set.clone()];
            assert_eq!(Patch::decode(&patch.encode()), Err(LogFault::Field), "{set:?}");
        }
        let mut patch = sample();
        patch.sets = vec![Set::place(object, [2; 16], &[]), Set::new(object, ALIVE, None)];
        assert!(Patch::decode(&patch.encode()).is_ok());
    }

    #[test]
    fn a_repeated_table_entry_or_an_index_past_it_is_refused() {
        let header = |out: &mut Vec<u8>| {
            out.push(PATCH_VERSION);
            out.extend_from_slice(&[9; 16]);
            out.extend_from_slice(&[7; 16]);
            out.extend_from_slice(&[1, 1, 0]);
        };
        let mut twice = Vec::new();
        header(&mut twice);
        twice.push(2);
        twice.extend_from_slice(&[1; 32]);
        twice.extend_from_slice(&[0, 0]);
        assert_eq!(Patch::decode(&twice), Err(LogFault::Table));

        let mut past = Vec::new();
        header(&mut past);
        past.push(1);
        past.extend_from_slice(&[1; 16]);
        past.extend_from_slice(&[1, 1, b'a']);
        past.extend_from_slice(&[1, 5, 0, 0]);
        assert_eq!(Patch::decode(&past), Err(LogFault::Table));
        past.truncate(past.len() - 3);
        past.extend_from_slice(&[0, 0, 0]);
        assert!(Patch::decode(&past).is_ok());
    }

    #[test]
    fn stamps_order_by_clock_then_writer_then_place() {
        let s = |clock, writer, index| Stamp { clock, writer: [writer; 16], index };
        assert!(s(2, 0, 0) > s(1, 9, 9));
        assert!(s(1, 2, 0) > s(1, 1, 9));
        assert!(s(1, 1, 2) > s(1, 1, 1));
        assert!(wins(s(1, 1, 1), Some(b"b"), s(1, 1, 1), Some(b"a")));
        assert!(!wins(s(1, 1, 1), None, s(1, 1, 1), Some(b"a")));
    }
}
