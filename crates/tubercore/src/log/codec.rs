//! The log's byte primitives: identities, varints, and a reader that
//! refuses rather than traps.

/// An object's, a writer's, or a scope's identity: sixteen bytes, minted
/// once and never reused.
pub type Id = [u8; 16];

/// Why bytes, or a request, were refused. Crosses the C boundary.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogFault {
    None = 0,
    /// The bytes end inside a value.
    Truncated = 1,
    /// A varint longer than ten bytes, not minimal, or past 2^63.
    Varint = 2,
    /// A patch, pack or space version this build does not read.
    Version = 3,
    /// An object or name table entry repeated, or an index out of range.
    Table = 4,
    /// A value the core's own fields cannot hold: a kind that is not
    /// UTF-8, a place without a parent or ending in a zero byte, an alive
    /// that is not one byte of 0 or 1, a name longer than 64 bytes.
    Field = 5,
    /// Bytes after the last value.
    Trailing = 6,
    /// Not a pack.
    Magic = 7,
    /// The pack's hash is not of its bytes.
    Hash = 8,
    /// The pack's signature is not its writer's.
    Signature = 9,
    /// A patch whose writer is not the pack's, or a writer whose identity
    /// is not its key's.
    Writer = 10,
    /// A patch whose scope is not the pack's.
    Scope = 11,
    /// Patch numbers that skip, or a pack whose numbers do not run on.
    Numbering = 12,
    /// An encrypted pack: this build cannot read one.
    Encrypted = 13,
    /// Ink the engine refused.
    Ink = 14,
    /// SQLite refused, or the file is not a space.
    Storage = 15,
    /// A patch already held with other bytes, or a stroke whose record is
    /// not the one held: a writer said two things under one number.
    Changed = 16,
    /// Nothing is held under that number.
    Missing = 17,
    /// A board's tile left as it was because one its stroke moved to or
    /// from was refused.
    Moved = 18,
}

impl From<rusqlite::Error> for LogFault {
    fn from(_: rusqlite::Error) -> LogFault {
        LogFault::Storage
    }
}

/// The largest number a varint may carry: SQLite's integers are signed.
pub const LIMIT: u64 = i64::MAX as u64;

pub fn put_varint(out: &mut Vec<u8>, mut value: u64) {
    assert!(value <= LIMIT, "{value} does not fit the log");
    while value >= 0x80 {
        out.push((value as u8) | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

pub fn put_bytes(out: &mut Vec<u8>, bytes: &[u8]) {
    put_varint(out, bytes.len() as u64);
    out.extend_from_slice(bytes);
}

pub struct Reader<'a> {
    pub bytes: &'a [u8],
    pub at: usize,
}

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8]) -> Reader<'a> {
        Reader { bytes, at: 0 }
    }

    pub fn left(&self) -> usize {
        self.bytes.len() - self.at
    }

    pub fn byte(&mut self) -> Result<u8, LogFault> {
        let byte = *self.bytes.get(self.at).ok_or(LogFault::Truncated)?;
        self.at += 1;
        Ok(byte)
    }

    pub fn take(&mut self, count: usize) -> Result<&'a [u8], LogFault> {
        if count > self.left() {
            return Err(LogFault::Truncated);
        }
        let bytes = &self.bytes[self.at..self.at + count];
        self.at += count;
        Ok(bytes)
    }

    pub fn id(&mut self) -> Result<Id, LogFault> {
        Ok(self.take(16)?.try_into().expect("sixteen bytes"))
    }

    pub fn array<const N: usize>(&mut self) -> Result<[u8; N], LogFault> {
        Ok(self.take(N)?.try_into().expect("N bytes"))
    }

    /// Unsigned LEB128, minimal, at most 2^63 - 1.
    pub fn varint(&mut self) -> Result<u64, LogFault> {
        let mut value = 0u64;
        for shift in (0..64).step_by(7) {
            let byte = self.byte()?;
            let part = u64::from(byte & 0x7F);
            if shift == 63 && part > 0 {
                return Err(LogFault::Varint);
            }
            value |= part << shift;
            if byte < 0x80 {
                if shift > 0 && byte == 0 {
                    return Err(LogFault::Varint);
                }
                return Ok(value);
            }
        }
        Err(LogFault::Varint)
    }

    /// A count of things each at least `each` bytes long: never more than
    /// the bytes left could hold, so a corrupt count cannot ask for a huge
    /// allocation.
    pub fn count(&mut self, each: usize) -> Result<usize, LogFault> {
        let count = self.varint()?;
        if count > (self.left() / each.max(1)) as u64 {
            return Err(LogFault::Truncated);
        }
        Ok(count as usize)
    }

    /// A length-prefixed run of bytes, as its range in the reader's bytes.
    pub fn span(&mut self) -> Result<std::ops::Range<usize>, LogFault> {
        let length = self.count(1)?;
        let start = self.at;
        self.at += length;
        Ok(start..self.at)
    }

    pub fn end(&self) -> Result<(), LogFault> {
        if self.at == self.bytes.len() { Ok(()) } else { Err(LogFault::Trailing) }
    }
}

pub fn sha256(parts: &[&[u8]]) -> [u8; 32] {
    use sha2::Digest;
    let mut hasher = sha2::Sha256::new();
    for part in parts {
        hasher.update(part);
    }
    hasher.finalize().into()
}

/// Sixteen bytes from the system's random source: a new identity.
pub fn mint() -> Id {
    let mut id = [0u8; 16];
    getrandom::fill(&mut id).expect("the system's random source");
    id
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn varints_round_trip_and_refuse_what_is_not_minimal() {
        for value in [0, 1, 127, 128, 300, 1 << 40, LIMIT] {
            let mut out = Vec::new();
            put_varint(&mut out, value);
            let mut reader = Reader::new(&out);
            assert_eq!(reader.varint(), Ok(value));
            assert!(reader.end().is_ok());
        }
        assert_eq!(Reader::new(&[0x80, 0x00]).varint(), Err(LogFault::Varint));
        assert_eq!(Reader::new(&[0xFF; 9]).varint(), Err(LogFault::Truncated));
        let mut past = vec![0xFF; 9];
        past.push(0x01);
        assert_eq!(Reader::new(&past).varint(), Err(LogFault::Varint));
    }

    #[test]
    fn a_count_cannot_ask_for_more_than_the_bytes_hold() {
        let mut out = Vec::new();
        put_varint(&mut out, 1_000_000);
        out.extend_from_slice(&[0; 10]);
        assert_eq!(Reader::new(&out).count(1), Err(LogFault::Truncated));
    }
}
