//! Codes and tokens. The database keeps a hash of each, so that somebody who
//! reads it can sign in with none of them.

use sha2::{Digest, Sha256};
use std::fmt::Write;

/// 32 letters and digits, about 190 bits.
#[must_use]
pub fn mint() -> String {
    loco_rs::hash::random_string(32)
}

/// Plain SHA-256, and not a password hash: what it hashes is never a word a
/// person chose, so there is nothing to guess.
#[must_use]
pub fn hash(secret: &str) -> String {
    hex(&Sha256::digest(secret.as_bytes()))
}

#[must_use]
pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().fold(String::with_capacity(bytes.len() * 2), |mut text, byte| {
        let _ = write!(text, "{byte:02x}");
        text
    })
}
