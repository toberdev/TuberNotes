//! The format's log: patches, their merge, packs, and the SQLite space.
//! `Docs/Format.md` says what each is and why; this is the one
//! implementation of it.

pub mod codec;
pub mod ffi;
pub mod ink;
pub mod pack;
pub mod patch;
pub mod position;
pub mod space;

pub use codec::{Id, LogFault, mint};
pub use pack::WriterKey;
pub use patch::{Patch, Set, Stamp};
pub use space::{Node, Space, TreeNode};
