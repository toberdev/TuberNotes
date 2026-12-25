# Working here

`AGENTS.md` says what the rules are, and `Docs/Contract.md` what the app must
do. This file says how to work here. It applies to people and agents alike.

## Set up

The app needs a Mac with Xcode 26 or newer, [XcodeGen](https://github.com/yonaskolb/XcodeGen)
and [Rust](https://rustup.rs):

```bash
brew install xcodegen
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cd apps/ipad
Tools/setup
open TuberNotes.xcodeproj
```

`Tools/setup` writes `Local.xcconfig` with your own signing team and generates
the project. Both files are yours alone and gitignored.

The commands below, and paths that begin `Tools/`, are run from `apps/ipad`. The
server has a README of its own, [`apps/server/README.md`](apps/server/README.md).

## The loop

1. Read the part of `Docs/Contract.md` about what you're changing.
2. Make the smallest change that does the job.
3. Build and test it with the commands CI runs.
4. Commit it with a Conventional Commits subject, and a `CHANGELOG.md` line if a
   person would notice the change. Say in the message what you checked and what
   you couldn't.

If a rule itself changed, rewrite `Docs/Contract.md` in place, in a commit of its
own whose subject starts with `docs(contract):`. The contract is in the present
tense and carries no history.

A defect found and not fixed goes in the code, at its own site, as a
`KNOWN DEFECT:` block.

## Commits, versions and the changelog

### Commit messages

Every commit subject follows
[Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):

```
<type>(<scope>): <what is now true>
```

| Type | For |
|---|---|
| `feat` | something a person can do that they could not before |
| `fix` | something that did not work and now does |
| `perf` | faster or lighter, with the same behaviour |
| `refactor` | the same behaviour, different code |
| `test` | tests only |
| `docs` | documentation only; `docs(contract)` for a rule change |
| `build` | `project.yml`, signing, the toolchain |
| `ci` | `.github/workflows/` |
| `chore` | anything else, release commits included |
| `revert` | undoing an earlier commit |

The scope is optional and names the area: a module without its `TN`
(`core`, `model`, `format`, `render`, `notebook`, `library`, `canvas`,
`editor`), `app`, `macaron`, `tools`, or `contract`. The description keeps
this repository's voice. It says what is now true rather than what you did:
`fix(notebook): a page still loading thumbnails from its files`.

- The body carries what it always has: why, and what evidence you have and
  don't. The one-line iPad check the device rule asks for (`AGENTS.md`,
  under **Definition of done**) goes there too.
- A breaking change puts `!` before the colon, `feat(format)!: …`, and adds
  a `BREAKING CHANGE:` footer that says what breaks. **Versions** below says
  what counts as breaking.
- Commits before this rule are not conventional. Leave them as they are:
  history is never rewritten to match.

### Versions

The version is `MARKETING_VERSION` in `project.yml`, always
`MAJOR.MINOR.PATCH`, per
[Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html).
`CURRENT_PROJECT_VERSION` is the build number, raised for every archive
(**A build for friends**); it is not part of the version.

For an app, the public API that SemVer protects is what a person relies on:
the notebooks and the library on disk, and what they can do in the app.

- **MAJOR**: an update takes away something a person relied on. A feature is
  removed, or a notebook that an earlier release wrote no longer opens.
- **MINOR**: something new (`feat`), or a format version bump. A bump lands
  with its migration step, so an older library still opens, but an older
  build refuses the library once this one has opened it, and the changelog
  entry says so.
- **PATCH**: fixes (`fix`, `perf`) that change nothing a person relies on.

While the version is `0.y.z`, anything may change. SemVer says that of major
version zero, and it is what *Burn things down with permission* in
`Docs/Contract.md` already allows. Until `1.0.0`, a breaking change raises
MINOR and everything else raises PATCH. When to go to `1.0.0` is the
maintainer's call. The natural point is the end of *Burn things down with
permission*, the first install outside the maintainer's own iPad, because from then on
a format change is a promise.

### The changelog

`CHANGELOG.md` follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/). It is
written by hand for someone installing a build, not generated from
`git log`.

- A change a person would notice adds one line under `## [Unreleased]`, in
  the same commit, in its group: Added, Changed, Deprecated, Removed, Fixed
  or Security. A `feat` is usually Added or Changed, a `fix` is Fixed, and a
  breaking change is Changed or Removed and says what breaks. `refactor`,
  `test`, `docs`, `build`, `ci` and `chore` usually add nothing.
- Say what changed for the person, not how: no commit types, no module
  names.
- Something added and taken out again before a release goes in neither list.
- It records what a release contains. It is not a progress document: nothing
  in it says what is underway.

### Cutting a release

1. Choose the version from what is under `[Unreleased]`, by the rules above.
2. Rename `## [Unreleased]` to `## [x.y.z] - YYYY-MM-DD`, and start an empty
   `## [Unreleased]` above it.
3. Update the links at the bottom of the file. `[Unreleased]` compares
   `vx.y.z...HEAD`. `[x.y.z]` compares the previous tag with `vx.y.z`, and
   the first release links to `releases/tag/vx.y.z`.
4. Set `MARKETING_VERSION` to `x.y.z`, raise `CURRENT_PROJECT_VERSION`, and
   run `xcodegen generate`.
5. Commit as `chore(release): x.y.z`, and tag that commit with an annotated
   tag: `git tag -a vx.y.z -m x.y.z`.
6. Push the commit and the tag, and archive the build from the tagged commit.

## CI is the arbiter

The generate/build/test commands live in `AGENTS.md`, under **Build** — their
one home. `.github/workflows/ci.yml` builds the same on macOS for pushes to
`main` and pull requests, runs the tests in groups side by side, runs the ink engine's Rust tests on Linux beside them, and keeps the
test log of every run as a downloadable artifact. `.github/workflows/server.yml`
tests the server and `crates/link`, and only runs when one of them changed.

CI does not build Release. A build for friends is an archive, and an archive is
Release, so that configuration is compiled when one is made, and
`Tools/device --release` compiles it on your own iPad. Building it on every
push cost macOS minutes, the dear kind, for a check those two already make.

The default gate never runs the benchmarks in `HistoryEntryCostTests`; it
reports them as skipped. They read the wall clock and process-wide memory, so
a simulator starved by other work fails them, and a gate that fails under load
teaches people to rerun it. They run only when `TN_BENCHMARKS` is set, which
the `TuberNotesBenchmarks` scheme does. Run them alone, on an idle machine:

```bash
xcodebuild test -project TuberNotes.xcodeproj -scheme TuberNotesBenchmarks \
  -only-testing:TNTests/HistoryEntryCostTests \
  -destination "platform=iOS Simulator,name=$(< Tools/pinned-simulator)"
```

`-only-testing` keeps the other suites out of the measurement. The
scheme cannot select the suite itself; its comment in `project.yml` says why.

**CI calls no script in `Tools/`, deliberately.** What "green" means has to stay
readable without running anything we would factor into it, so the workflow
spells out `xcodebuild` and its few guard lines rather than calling a program.
`Tools/` is a convenience; it never decides whether work is done.

The simulator is pinned on purpose. A moving destination makes results
incomparable between runs, and runner images have shipped an Xcode whose
matching iOS runtime was absent — which surfaces from `xcodebuild` as an opaque
destination error.

`Tools/pinned-simulator` holds that name and is the only place it is written —
`ci.yml` and the commands in `AGENTS.md` read it. It is a bare value with no
`KEY=`, because the device name contains spaces and parentheses and so is not
valid shell to `source`. There is no fallback anywhere: a missing pin fails the
run naming the file, per the contract's rule that nothing is silently
defaulted.

**Green CI means it compiled and the tests passed. That is all it means.** It
is not evidence about ink, and saying otherwise in a commit message is lying
about the state of the project.

## Device evidence

The simulator has no Apple Pencil. Drawing, erasing, palm rejection, and
pressure cannot be proven off-device at all, so some changes are not finishable
by CI no matter how green it is. Which changes need evidence from a physical
iPad is stated once, in `AGENTS.md` under **Definition of done**.

When a change needs it and it was not done, say so in the commit message. That
is a legitimate answer; quietly skipping it is not.

## Device work

```bash
Tools/device --check      # every precondition, then stop
Tools/device --install    # ...then build and install, but no capture session
Tools/device              # ...then build, install, launch, and capture
Tools/device --release    # any of the above, built -configuration Release
```

One command, every precondition: toolchain, signing, and the iPad itself. It
distinguishes two kinds of not-ready, and so does its exit code:

| Verdict | Exit | Meaning |
|---|---|---|
| READY | 0 | you can build and run on the iPad |
| BLOCKED | 2 | something physical must change — plug in, unlock, trust |
| MISCONFIGURED | 1 | something in this repo or toolchain is wrong |

BLOCKED is not a failure; MISCONFIGURED is. Confusing the two is how someone
ends up "fixing" a signing config to work around an unplugged cable.

Every check prints a remedy line. Notable ones: Developer Mode status, pairing
state, DDI availability, and whether iPadOS is a major release past the
installed SDK (that Xcode cannot install to it).

Diagnose with this before touching `project.yml`. Most device failures are a
locked screen.

There is no separate preflight command, on purpose: nobody runs preflight for
pleasure, they run it after a device build already failed, and a two-command
dance is what gets skipped under pressure.

### What the capture gives you

A plain run builds for that specific iPad, installs, and launches with
`devicectl --console` and `TN_TRACE=1`, streaming the app's own trace to
`Artifacts/device/<utc>-<sha>/console.log`. Ctrl-C ends the session and prints:

- the build and device identity: iPad, iPadOS, UDID, SHA, branch, clean or
  dirty, configuration, launch environment, bundle id, and the console's path;
- any crash, with the first trap line and what surrounded it;
- how many `TN[violation]` lines the app wrote, with the first one in context;
- how many pages were appended (`appended page`).

`Tools/device --digest <console.log>` prints the same summary, less the
identity, for any saved console: a past capture, or one copied out of Xcode
after running from there.

Two things it will not do. It renders **no verdict about your branch** — the
last line it prints says so, because ink is a maintainer's judgment and a tool
that scored it would be usurping one. And it is **never consumed by CI**:
everything it writes comes from an untrusted machine and is trivially forgeable,
so a human cites it and nothing verifies it.

`TNLog`'s stderr mirror is present in **every** configuration, Release
included, and is gated on `TN_TRACE` alone. That is deliberate: a build for
friends (below) is an archive, and an archive is Release, so a mirror only Debug
carried would be compiled out of the one build they hold. `Tools/device
--release` builds and captures that configuration on your own iPad.

If the capture says `NO TRACE CAPTURED`, believe it, and look for a launch that
did not set `TN_TRACE` or an attach to an already-running process — a summary of
an empty stream would otherwise read as "nothing went wrong."

A crash is reported as a crash. A Swift trap writes `Fatal error:` and can
happen before the app logs anything at all; the digest looks for a trap
**before** it decides a stream is empty, because the alternative is the most
alarming outcome wearing the words of the most boring one. In Release a
`TNPrecondition` trap prints no `Fatal error:`, so the `TN[violation]` line it
writes first is all that crash leaves, and the digest says so.
`Tools/device-tests` holds the digest against a fixture per outcome — crash
with no trace, crash after a trace, native crash, violation with no trap text,
empty, no-trace, and clean. Run it when you touch the digest; CI does not, per
the rule above.

## A build for friends

A friend's iPad runs an archive, signed by the Apple Developer Program team and
distributed ad hoc. Signing, the team, and the bundle id are the maintainer's to
change. Settle the bundle id before the first friend installs: their notebooks
live in that app's container, and a build with another id cannot see them.

1. Raise `CURRENT_PROJECT_VERSION` in `project.yml` and run `xcodegen
   generate`. Each build gets its own number, which is how a crash report
   finds its archive.
2. In Xcode, pick **Any iOS Device (arm64)** and choose **Product → Archive**.
   The scheme archives Release.
3. Keep the `.xcarchive` the Organizer lists. It holds that build's dSYM, and
   Release drops a `TNPrecondition` trap's message, so a friend's crash report
   reads only against that dSYM.
4. **Distribute App → Release Testing** (or **Ad Hoc**). `TN_DEVELOPMENT_TEAM`
   in `Local.xcconfig` must name the program team: a personal team cannot
   export ad hoc, and its profiles expire after seven days. The build installs
   only on iPads whose UDIDs are registered with the team.
5. Install the `.ipa` on each iPad from **Window → Devices and Simulators**.

## Rules for any check you add

These rules apply to tests and CI steps just as well.

**A check that has never failed is decoration.** Before trusting a new one,
deliberately break the thing it guards, confirm it fails, then revert. A check
can be dead without looking it — a `|` inside a regex collides with a `|`
field separator and silently truncates the pattern — and only a planted
violation exposes it.

**Fail closed, not open.** Express a rule as an *allowlist of what may do the
forbidden thing*, not a blocklist of known-bad names, so a new file breaks the
check without anyone remembering to update anything. A blocklist only catches
violations someone already thought of.

**A green run with zero tests is a false pass.** `xcodebuild` exits 0 when a
scheme runs nothing, so `ci.yml` greps the log for evidence tests actually
executed. Apply the same suspicion anywhere a tool can succeed by doing
nothing.

**Watch for false positives too.** A check that cries wolf gets disabled by the
next person, which is worse than not having it.

## Free checks — use them

- **Swift 6 language mode.** Compiler-enforced actor isolation turns "no work on
  the Pencil path" from a code-review opinion into a build error.
- **Warnings as errors** (`SWIFT_TREAT_WARNINGS_AS_ERRORS`). A deprecated call
  becomes a build error the moment it is written, not a review comment.
- **Runtime ownership.** Each `EditorBinding` constructs and retains its
  canvas runtime once. There is one `InkSurfaceView` construction site, but no
  process-global singleton: every open tab owns its own runtime.

## Cancellation

Background work nobody will use must **stop**, not merely be ignored. A
five-page flick used to run every superseded decode to completion, competing
with the Pencil for the same CPU — which loses against this project's own
priority order before anything is measured.

One idiom, in two halves that are used together:

- **Structured cancellation where the work is droppable.** Hold the `Task`,
  cancel it the moment its result stops being wanted, and check
  `Task.isCancelled` at honest checkpoints inside the work — before a decode,
  between layers, after an `await` that could have taken a while, before a
  page-sized allocation. Checkpoints go where the expense is; a check that
  guards nothing is decoration.
- **A currency check at the moment a result is installed, and only there.**
  Cancellation is asynchronous, so a decode that finished microseconds before
  the cancel landed is still a completed result looking for somewhere to go.
  The install site compares — a generation counter, a request equality — and
  that comparison, not the cancel, is what makes a wrong picture impossible.

So: cancel so the work stops, compare so what already finished cannot install
stale. **A generation counter with no cancellation is wasted work; a cancel
with no comparison is a race.** Sites that only compare, with no droppable
work behind them, say at the declaration why comparison is the whole answer.

**Dedup is not staleness.** `Notebook.loads` answers "is someone already
loading this page?" — not "is this still wanted?". It is not a cancellation
mechanism and must not become one. Each such structure says which question
it answers where it is declared.

**Some work may never be cancelled**, because cancelling it loses ink or
strands it. Nothing joins this list without a reason of the same kind:

| Task | Why it is protected |
|---|---|
| `Notebook.currentSave` | it holds the captured values of a pass; cancelled, the pages stay dirty with no pass to clear them, and the retry buffer is never filled |
| `AppDesk.leaseFlush` | the last write the process gets, holding the execution lease that buys the time to finish it |
| the serialize hop in `Notebook.performSave` | the bytes of a save in progress; `Task.detached` makes it uncancellable by construction rather than by anyone remembering |
| the final ink report | synchronous by contract (`Contract.md` — Navigation and the window) and not a task at all; it must never become one |

A cancelled `Task.sleep` is the ordinary outcome, not a failure. It is written
`try? await Task.sleep(…)` followed by a `Task.isCancelled` check wherever
cancellation must stop what comes next: `Task.sleep` throws only
`CancellationError`, so `try?` hides nothing else.

## Getting off the main actor

Three idioms exist. Each has one situation, chosen by what the work owns:

| Situation | Idiom | Why |
|---|---|---|
| off-main work over shared mutable state | `actor` | serialized access is the type's job rather than a convention — `SpaceStore`, `Renderer` |
| heavy work over values, owning no state | `nonisolated` (usually `static`) `async func` | runs on the generic executor, so it never occupies an actor's queue behind another page's request — and it runs *in the caller's task*, so it inherits the cancellation the checkpoints above depend on |
| a *synchronous* call that must leave the main actor, or work that must outlive its caller | `Task.detached` | the only two honest reasons, and the site names which one it is |

The middle row is the default for anything expensive. Reach for the third
sparingly: detaching also detaches cancellation, which is a feature exactly
once — for protected work — and a silent leak of effort everywhere else.

## When a test fails, find out who is wrong

The assertion is wrong at least as often as the code. `UIScrollView` reports
`contentSize` already multiplied by `zoomScale`: an assertion expecting the
unzoomed page width sees `612 × 1.3399 = 819.99` and reads as the canvas
ignoring page space — but the implementation is right and the assertion is
wrong. "Fixing" that in the code silently corrupts page space to view space,
the precise failure the data contract exists to prevent.

Diagnose before you edit. Compute the number the framework gave you and see
whether it means something.

## Do not test what the environment cannot express

Some properties are simply not observable here, and pretending otherwise
produces a green run that proves nothing:

- `undoManager` walks the responder chain, so an unhosted controller always
  reports `nil`. Undo/redo is device evidence, not a unit test.
- The simulator has no Apple Pencil. Drawing, erasing, palm rejection, and
  pressure cannot be proven off-device at all.

When you hit one of these, do not weaken the assertion until it passes. Delete it
and say in the commit message what only an iPad can show.

## Project structure

- **`project.yml` is the only project source** — stated in `AGENTS.md`, under
  **Build**, so agents see it every session. Never edit the project in Xcode
  and expect it to survive.
- **Anything that differs per developer lives in `Local.xcconfig`**, which is
  gitignored and written by `Tools/setup`. Signing team, bundle prefix, and
  which iPad is yours are there. Putting a team ID in `project.yml` makes every
  peer's checkout permanently dirty, so a signing fix belongs in
  `Local.xcconfig` every time. `Local.xcconfig.example` carries a deliberately
  invalid placeholder team rather than a real one — a real ID there would be one
  person's, and anyone who copied the file instead of running `Tools/setup`
  would sign against it and get an error naming the wrong cause.
- Bundle ID defaults to `com.performave.tubernotes`. Change the prefix if two
  people share one iPad.
- `Artifacts/` holds build and test logs and captured device sessions. It is
  regenerated and gitignored — cite paths from it as evidence, never commit it.
- **`Tools/` is four files and no shared library.** `pinned-simulator` is one
  line of data; `setup` gets a clone to an Xcode window; `device` runs the iPad
  loop; `device-tests` holds `device`'s digest against fixtures. There is
  deliberately no shared library: a library that does work at *source* time
  hands its caller values cached before the caller's world exists. Two
  scripts sharing a few lines of `sed` should duplicate them. Nothing in
  `Tools/` decides whether work is done.

## Scope discipline

The contract's hardest rule to follow is *the smallest change that does the
job*. The pressure to add the next abstraction is constant and it always
feels justified. Concretely:

- No `import UIKit` outside `TNCanvas`, `TNEditor`, the app, and
  `TextTypesetting.swift` in `TNModel`.
- The live canvas count is bounded by a small constant and must not grow with
  page count.

The first is machine-checked by `TuberNotesTests/ContractStructureTests.swift`,
along with the single `InkSurfaceView` construction site and file I/O confined to
`PosixFileSystem`, `LibraryStore`, and `ImportReader`. The second is not, and
neither is the forbidden-pattern list — those hold only as far as review holds
them.

Those checks are tests rather than a script on purpose. They run inside the
thing that already decides, they fail like any other test so no second verdict
vocabulary exists, and **the checker has its own tests**: a structural check
can go silently dead, or fail on a *comment* that merely names the API it
polices, and each failure mode stays caught only by a permanent
planted-violation test. If you add a rule there, add the planted-violation
test with it.

## Ask instead of guessing

Some decisions cannot be derived from the documents, and guessing at them
silently wastes the work: which iPad to trust when the Mac is paired with
several, how far to go in one session, whether a rule covers developer tooling
as well as application code. Guessing produces work that gets thrown away. Ask,
then proceed.

Never make the human-only judgments. Pencil feel, stroke fidelity, palm
rejection, and pan/zoom quality are judged by a maintainer on the device.
Record the journey, produce the artifacts, and leave the verdict alone.
