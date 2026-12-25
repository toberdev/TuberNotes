# How the pens are described

| | |
|---|---|
| [behavior.md](behavior.md) | what the four pens do in every brush version, and the functions the app calls |
| [numbers.md](numbers.md) | every fixed number |

The pens in `crates/tubercore/src` (`average`, `curve`, `ffi`, `geometry`, `mesh`, `pen` and
`stroke`) are a clean-room implementation of these two files.

A change to what a pen draws is a new brush version (`Docs/Contract.md`), and is described here.
