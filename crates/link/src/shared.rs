//! The key a person's iPads share, and what each does with it here: proves to
//! another that it has it, and hands it to a new one.

use blake3::Hash;
use iroh::{EndpointId, endpoint::Connection};

use crate::Fault;

/// The app's own key to the mailbox, as its keychain holds it (`CloudKey` in
/// `Modules/TNSync/CloudKey.swift`): an identity and 32 random bytes. Nothing
/// here reads into it.
#[derive(Clone, PartialEq, Eq)]
pub struct Shared([u8; Shared::BYTES]);

/// Who opened the connection says one thing and who took it another, so
/// neither can hand the other's words back.
#[derive(Clone, Copy)]
pub(crate) enum Side {
    Opened,
    Took,
}

impl Shared {
    pub const BYTES: usize = 48;

    #[must_use]
    pub fn new(bytes: [u8; Self::BYTES]) -> Self {
        Self(bytes)
    }

    #[must_use]
    pub fn bytes(&self) -> &[u8; Self::BYTES] {
        &self.0
    }

    /// What only someone with the key can say, and only on this connection:
    /// it is made with a secret of the connection's own, so passing it along
    /// another one is no use.
    pub(crate) fn proof(&self, connection: &Connection, side: Side) -> Result<Hash, Fault> {
        let mut own = [0; 32];
        connection.export_keying_material(&mut own, b"TuberNotes link", b"").map_err(|_| Fault::Offline)?;
        let key = blake3::derive_key("TuberNotes link 1: this iPad has the shared key", &self.0);
        let mut hasher = blake3::Hasher::new_keyed(&key);
        hasher.update(match side {
            Side::Opened => b"opened",
            Side::Took => b"took  ",
        });
        hasher.update(&own);
        Ok(hasher.finalize())
    }
}

impl std::fmt::Debug for Shared {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Shared")
    }
}

/// 32 bytes nobody could guess.
pub(crate) fn random() -> [u8; 32] {
    let mut bytes = [0; 32];
    getrandom::fill(&mut bytes).expect("the system has random bytes");
    bytes
}

/// What a new iPad says first: its number, hidden. It can't pick another once
/// it has seen the other iPad's.
pub(crate) fn hidden(new: EndpointId, old: EndpointId, number: &[u8; 32]) -> Hash {
    let mut hasher = blake3::Hasher::new_derive_key("TuberNotes link 1: a new iPad's number, hidden");
    hasher.update(new.as_bytes()).update(old.as_bytes()).update(number);
    hasher.finalize()
}

/// The six digits both iPads show. Someone standing between the two has other
/// keys than theirs, and one chance in a million that the digits still match.
pub(crate) fn code(new: EndpointId, old: EndpointId, news: &[u8; 32], olds: &[u8; 32]) -> u32 {
    let mut hasher = blake3::Hasher::new_derive_key("TuberNotes link 1: the code both iPads show");
    hasher.update(new.as_bytes()).update(old.as_bytes()).update(news).update(olds);
    let first: [u8; 8] = hasher.finalize().as_bytes()[..8].try_into().expect("eight of 32");
    u32::try_from(u64::from_le_bytes(first) % 1_000_000).expect("six digits")
}

#[cfg(test)]
mod tests {
    use iroh::SecretKey;

    use super::*;

    #[test]
    fn the_code_is_of_these_two_ipads_and_these_numbers() {
        let [a, b, c] = [1, 2, 3].map(|n| SecretKey::from_bytes(&[n; 32]).public());
        let told = code(a, b, &[1; 32], &[2; 32]);
        assert!(told < 1_000_000);
        assert_eq!(told, code(a, b, &[1; 32], &[2; 32]));
        for other in [code(a, c, &[1; 32], &[2; 32]), code(b, a, &[1; 32], &[2; 32]), code(a, b, &[2; 32], &[1; 32])] {
            assert_ne!(told, other);
        }
        assert_ne!(hidden(a, b, &[1; 32]), hidden(a, b, &[2; 32]));
    }
}
