<p align="center">
  <img src="images/spud.webp" width="140" alt="The TuberNotes potato">
</p>

<h1 align="center">TuberNotes</h1>

<p align="center">A free notebook for iPad and Apple Pencil.</p>

<br>

![A page of handwritten calculus notes in TuberNotes, with a graph and a sticky note](images/page.webp)

TuberNotes is an app for handwritten notes. It has notebooks and whiteboards, opens PDFs, Word documents and PowerPoint decks as pages you can write on, and can search your handwriting.

It isn't out yet, but the code is here and you can [build it yourself](#building-it).

## Writing

There are fountain, ball and brush pens, and a highlighter. Hold the Pencil still at the end of a line and the line goes straight. Do the same with a rough circle or box and it's tidied up. Scribble over a word to erase it.

Squeeze an Apple Pencil Pro and your tools open in a wheel around the tip, so you don't have to reach for the toolbar. Other Pencils can open it too, by holding the tip still.

<p align="center">
  <img src="images/wheel.webp" width="640" alt="The wheel of tools open over a page, with the highlighter picked and its colors and widths beside it">
</p>

## Studying

Tape covers an answer until you tap it. A question and its answer can also become a flashcard, in your own handwriting, and it comes back around the time you'd forget it.

If you record a lecture, it's transcribed on the iPad while you write.

## Asking about a page

Ask can read the page you're on, or only the part you circle. It'll check your work, quiz you, or find the page in another notebook where you wrote something down. Its notes go on a layer of their own, and you can clear them without touching your writing.

It uses your ChatGPT plan, or your own API key for Claude or OpenAI. The rest of the app works without one.

![Ask open beside the same page, with two notes written next to the work](images/ask.webp)

## Coming from Goodnotes

Back up Goodnotes to a file and open that file in TuberNotes. Your notebooks land in the folders they were in, and you can still edit the handwriting. Audio recordings don't come across, and dashed lines turn solid.

To take your notes somewhere else, export them as PDFs or images.

## Building it

You need a Mac with Xcode 26 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and [Rust](https://rustup.rs).

```bash
brew install xcodegen
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cd apps/ipad
Tools/setup
open TuberNotes.xcodeproj
```

`Tools/setup` finds your Apple signing team and makes the Xcode project. Pick an iPad simulator and run it, or plug in an iPad and use `Tools/device`.

| Folder | What's in it |
|---|---|
| [`apps/ipad`](apps/ipad) | the app |
| [`apps/server`](apps/server) | the website, accounts, and sync for iPads that aren't awake at the same time |
| [`crates/tubercore`](crates/tubercore) | the ink engine and the file format, in Rust |
| [`crates/link`](crates/link) | the connection between iPads, in Rust |
| [`Docs`](Docs) | the rules the app follows, its file format and its design |

The server is optional, and [its README](apps/server/README.md) says how to run it with Docker. If you want to change something, start with [CONTRIBUTING.md](CONTRIBUTING.md).

## When it's out

It'll need an iPad with iPadOS 26 or later. To hear about it, choose **Watch → Custom → Releases** at the top of this page.

<br>

<sub>TuberNotes isn't made by or connected with Goodnotes or Apple. Goodnotes, iPad and Apple Pencil are trademarks of their owners.</sub>
