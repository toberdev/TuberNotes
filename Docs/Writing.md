# Writing interface text

These rules cover every string a person reads in TuberNotes: labels,
buttons, menus, settings, popovers, dialogs, empty states, errors and the
Ask pane. Check new or changed text against them before committing it.

The maintainer's verdict on the app's text, 2026-12-18: it reads "corny,
like AI". The usual causes are a sentence explaining a control the control
already explains, a promise about what the app won't do, and words a person
wouldn't say. These rules come from the maintainer's Convoy panel
(`docs/writing.md` in ConvoyPanel/panel), adapted for an iPad app.

## Checklist

1. **Cut what the screen already says.** If a title, label, icon or the
   control itself already says it, don't repeat it. A setting gets no line
   under it when its name and its choices say what it does. If there's
   nothing the reader can act on, write nothing. Most settings need no
   footer at all.
2. **Labels are phrases; explanations are sentences.** Titles, headings,
   buttons, menu items, field labels and badges are the shortest phrase
   that works, with no period. Errors and dialog bodies are full sentences.
3. **Be specific.** Name the thing and what happens to it. A delete dialog
   asks `Delete <name>?` and its body says what goes with it. It never asks
   `Are you sure?`.
4. **Errors say what went wrong, then what to do.** Don't blame the reader,
   and don't use "oops", "sorry" or "please". Put the fix in its own
   sentence at the end.
5. **Write the way you'd say it.** Use contractions and the active voice.
   Avoid words the reader doesn't use ("provider", "custody", "composite",
   "instrument", "recoloured") and things acting like people. Read it
   aloud.
6. **No reassurance and no policy.** Don't tell the reader what the app
   won't do, where their data goes or what another company allows, unless
   they asked or must decide something because of it. Privacy facts live in
   one place a person can find, not under every control.
7. **Use "your" only when the sentence needs it.** Write `Pages`, not
   `Your pages`. Never use "we".
8. **One word per thing.** An action or object has the same name on the
   button, in the popover title, in the menu and in the toast.
9. **Follow the system's words** where iPadOS already names something:
   `Share`, `Duplicate`, `Move to Trash`, `Done`, `Cancel`, `Undo`.

## Conventions

| | Use | Don't use |
|---|---|---|
| Capitalization | Sentence case everywhere, titles and buttons included: `New notebook`, `Add page`, `Match the app`. Proper nouns keep their capitals (`Apple Pencil`, `ChatGPT`). | `New Notebook`, `Add Page` |
| Spelling | US English: `color`, `gray`, `canceled`. | `colour`, `recoloured` |
| Empty states | `No favorites`. Add a second line only when there's an action: `Tap the star on a notebook to add it.` | A paragraph about what will happen later |
| Delete dialogs | Title `Delete <name>?`, then the consequence. End with `This can't be undone.` only when that's true and not obvious. | `Are you sure you want to delete this?` |
| Create flows | The button and what it opens use the same words: `New notebook` opens `New notebook`. | `New Notebook` opening `Create` |
| Settings | A section title, rows with short labels, and a footer only when a choice has a consequence the label can't show. | A paragraph under every group |
| Placeholders | What to type: `Ask about this page`. | Instructions or a sales line |

## Before and after

Strings from the build of 2026-12-18:

| Before | After | Rule |
|---|---|---|
| `This notebook follows Settings, so its pages are light now.` | Removed: the selected choice shows it | 1 |
| `Pages turn dark with the app, and every colour is drawn to read on them. A notebook can keep its own from its tab. Photos and PDF pages are never recoloured, and exports are always light.` | Removed, or at most `Photos and PDFs stay light.` | 1, 5, 6 |
| `Following the system does what Settings, under Apple Pencil, names for that gesture. Squeeze needs Apple Pencil Pro.` | `Squeeze needs Apple Pencil Pro.` | 1, 5 |
| `Questions go from this iPad straight to the provider, on your plan or your key, and only when you press send.` | Removed | 6 |
| `Anthropic doesn't let other apps use a Claude plan` | `Not available` alone, or the row removed | 6 |
| `Add page (same paper as the current page)` | `Add page` | 1, 2 |
| `Takes every stroke it touches, whole.` | `Erases whole strokes` | 2, 5 |
| `For the top row. Classic's tabs run the width of the screen and scroll.` | Removed: the drawing next to each choice shows it | 1 |

## Sources

- [Apple Human Interface Guidelines: Writing](https://developer.apple.com/design/human-interface-guidelines/writing)
- [WWDC22: Writing for interfaces](https://developer.apple.com/videos/play/wwdc2022-10037)
