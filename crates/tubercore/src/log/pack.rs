//! Packs: one writer's run of patches in one scope, hashed and signed once
//! (Docs/Format.md, *Packs*).

use super::codec::*;
use super::patch::decode_spans;
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};

pub const PACK_MAGIC: &[u8; 4] = b"TNPK";
pub const PACK_VERSION: u8 = 1;
pub const FLAG_ENCRYPTED: u8 = 1;

/// A writer's key. Its identity is the first sixteen bytes of SHA-256 of
/// its public half, so no one can write under another's name.
pub struct WriterKey {
    key: SigningKey,
}

impl WriterKey {
    pub fn generate() -> WriterKey {
        let mut secret = [0u8; 32];
        getrandom::fill(&mut secret).expect("the system's random source");
        WriterKey::from_secret(secret)
    }

    pub fn from_secret(secret: [u8; 32]) -> WriterKey {
        WriterKey { key: SigningKey::from_bytes(&secret) }
    }

    pub fn secret(&self) -> [u8; 32] {
        self.key.to_bytes()
    }

    pub fn public(&self) -> [u8; 32] {
        self.key.verifying_key().to_bytes()
    }

    pub fn id(&self) -> Id {
        writer_id(&self.public())
    }
}

pub fn writer_id(public: &[u8; 32]) -> Id {
    sha256(&[public])[..16].try_into().expect("sixteen bytes")
}

/// A pack's bytes before its hash: the header and the patches.
fn body(scope: &Id, public: &[u8; 32], first: u64, patches: &[&[u8]]) -> Vec<u8> {
    let length: usize = patches.iter().map(|p| p.len() + 4).sum();
    let mut out = Vec::with_capacity(96 + length + 96);
    out.extend_from_slice(PACK_MAGIC);
    out.push(PACK_VERSION);
    out.push(0);
    out.extend_from_slice(scope);
    out.extend_from_slice(public);
    put_varint(&mut out, first);
    put_varint(&mut out, patches.len() as u64);
    let mut payload = Vec::with_capacity(length);
    for patch in patches {
        put_bytes(&mut payload, patch);
    }
    put_bytes(&mut out, &payload);
    out
}

/// The pack of `patches`, the encoded patches `first`, `first + 1`, ...
/// of `key`'s writer in `scope`. Each is checked as a reader will check it.
pub fn seal(key: &WriterKey, scope: Id, first: u64, patches: &[&[u8]]) -> Result<Vec<u8>, LogFault> {
    check_run(&scope, &key.id(), first, patches)?;
    let mut out = body(&scope, &key.public(), first, patches);
    let hash = sha256(&[&out]);
    let signature = key.key.sign(&hash);
    out.extend_from_slice(&hash);
    out.extend_from_slice(&signature.to_bytes());
    Ok(out)
}

/// A pack put back together from patches held and the signature it came
/// with: the same bytes, so it can be passed on without its writer.
pub fn assemble(scope: Id, public: [u8; 32], first: u64, patches: &[&[u8]], signature: [u8; 64]) -> Vec<u8> {
    let mut out = body(&scope, &public, first, patches);
    let hash = sha256(&[&out]);
    out.extend_from_slice(&hash);
    out.extend_from_slice(&signature);
    out
}

fn check_run(scope: &Id, writer: &Id, first: u64, patches: &[&[u8]]) -> Result<(), LogFault> {
    if first == 0 || patches.is_empty() {
        return Err(LogFault::Numbering);
    }
    for (offset, patch) in patches.iter().enumerate() {
        let spans = decode_spans(patch)?;
        if spans.writer != *writer {
            return Err(LogFault::Writer);
        }
        if spans.scope != *scope {
            return Err(LogFault::Scope);
        }
        if spans.number != first + offset as u64 {
            return Err(LogFault::Numbering);
        }
    }
    Ok(())
}

/// What a pack held, every patch in it checked.
pub struct Opened<'a> {
    pub scope: Id,
    pub public: [u8; 32],
    pub writer: Id,
    pub first: u64,
    pub patches: Vec<&'a [u8]>,
    pub signature: [u8; 64],
}

pub fn open(bytes: &[u8]) -> Result<Opened<'_>, LogFault> {
    let mut reader = Reader::new(bytes);
    if reader.take(4)? != PACK_MAGIC {
        return Err(LogFault::Magic);
    }
    if reader.byte()? != PACK_VERSION {
        return Err(LogFault::Version);
    }
    let flags = reader.byte()?;
    if flags & FLAG_ENCRYPTED != 0 {
        return Err(LogFault::Encrypted);
    }
    if flags != 0 {
        return Err(LogFault::Version);
    }
    let scope = reader.id()?;
    let public: [u8; 32] = reader.array()?;
    let first = reader.varint()?;
    let count = reader.varint()?;
    let payload = reader.span()?;
    let hashed = reader.at;
    let hash: [u8; 32] = reader.array()?;
    let signature: [u8; 64] = reader.array()?;
    reader.end()?;
    if sha256(&[&bytes[..hashed]]) != hash {
        return Err(LogFault::Hash);
    }
    let key = VerifyingKey::from_bytes(&public).map_err(|_| LogFault::Signature)?;
    key.verify_strict(&hash, &Signature::from_bytes(&signature)).map_err(|_| LogFault::Signature)?;

    let mut inner = Reader::new(&bytes[payload.clone()]);
    let mut patches = Vec::new();
    while inner.left() > 0 {
        let span = inner.span()?;
        patches.push(&bytes[payload.start + span.start..payload.start + span.end]);
    }
    if patches.len() as u64 != count {
        return Err(LogFault::Numbering);
    }
    let writer = writer_id(&public);
    check_run(&scope, &writer, first, &patches)?;
    Ok(Opened { scope, public, writer, first, patches, signature })
}

#[cfg(test)]
mod tests {
    use super::super::patch::{Patch, Set};
    use super::*;

    fn patches(key: &WriterKey, scope: Id, numbers: std::ops::RangeInclusive<u64>) -> Vec<Vec<u8>> {
        numbers
            .map(|number| {
                Patch {
                    scope,
                    writer: key.id(),
                    number,
                    clock: number * 2,
                    time_ms: 0,
                    sets: vec![Set::kind([number as u8; 16], "stroke")],
                }
                .encode()
            })
            .collect()
    }

    #[test]
    fn a_pack_opens_to_what_was_sealed() {
        let key = WriterKey::generate();
        let scope = mint();
        let bodies = patches(&key, scope, 4..=6);
        let refs: Vec<&[u8]> = bodies.iter().map(Vec::as_slice).collect();
        let pack = seal(&key, scope, 4, &refs).unwrap();
        let opened = open(&pack).unwrap();
        assert_eq!(opened.writer, key.id());
        assert_eq!(opened.first, 4);
        assert_eq!(opened.patches, refs);
        assert_eq!(assemble(scope, key.public(), 4, &refs, opened.signature), pack);
    }

    #[test]
    fn a_pack_is_refused_whole_for_any_byte_changed() {
        let key = WriterKey::generate();
        let scope = mint();
        let bodies = patches(&key, scope, 1..=2);
        let refs: Vec<&[u8]> = bodies.iter().map(Vec::as_slice).collect();
        let pack = seal(&key, scope, 1, &refs).unwrap();
        for at in 0..pack.len() {
            let mut bad = pack.clone();
            bad[at] ^= 0x01;
            assert!(open(&bad).is_err(), "byte {at} changed and the pack opened");
        }
        assert!(open(&pack[..pack.len() - 1]).is_err());
    }

    #[test]
    fn a_writer_cannot_seal_another_writers_patches_or_a_broken_run() {
        let key = WriterKey::generate();
        let other = WriterKey::generate();
        let scope = mint();
        let theirs = patches(&other, scope, 1..=1);
        assert_eq!(seal(&key, scope, 1, &[&theirs[0]]).err(), Some(LogFault::Writer));
        let mine = patches(&key, scope, 1..=3);
        assert_eq!(seal(&key, scope, 1, &[&mine[0], &mine[2]]).err(), Some(LogFault::Numbering));
        assert_eq!(seal(&key, mint(), 1, &[&mine[0]]).err(), Some(LogFault::Scope));
    }

    #[test]
    fn a_pack_signed_by_one_key_under_anothers_name_is_refused() {
        let key = WriterKey::generate();
        let other = WriterKey::generate();
        let scope = mint();
        let bodies = patches(&key, scope, 1..=1);
        let mut pack = seal(&key, scope, 1, &[&bodies[0]]).unwrap();
        // Swap in another public key and re-hash: the signature no longer holds.
        pack[22..54].copy_from_slice(&other.public());
        let hashed = pack.len() - 96;
        let hash = sha256(&[&pack[..hashed]]);
        pack[hashed..hashed + 32].copy_from_slice(&hash);
        assert_eq!(open(&pack).err(), Some(LogFault::Signature));
    }

    #[test]
    fn an_encrypted_pack_is_refused_by_its_flag() {
        let key = WriterKey::generate();
        let scope = mint();
        let bodies = patches(&key, scope, 1..=1);
        let mut pack = seal(&key, scope, 1, &[&bodies[0]]).unwrap();
        pack[5] = FLAG_ENCRYPTED;
        assert_eq!(open(&pack).err(), Some(LogFault::Encrypted));
    }
}
