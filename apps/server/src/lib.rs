//! The TuberNotes server: accounts, which iPads are whose, and a small mailbox
//! for changes an iPad was not awake to take. It holds no notebooks, and what
//! waits in the mailbox it can't read.

pub mod app;
pub mod controllers;
pub mod data;
pub mod initializers;
pub mod mailers;
pub mod models;
pub mod tasks;
