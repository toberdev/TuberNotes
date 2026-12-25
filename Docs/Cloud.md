# Backup and sync

How a library gets to the person's own cloud storage and back, and how
their iPads sync with each other. For a cloud service there is no
TuberNotes server in between: the app talks to the service, and the service
holds files. `Docs/Format.md` says what a patch and a pack are; the rules that
bind are in `Docs/Contract.md`, *Backup and sync*. The code is
`Modules/TNSync`.

## What a service is asked for

List a folder, read a file, replace a file, delete a file. Nothing else is
assumed: a list may be old, a write may be cut off, and two iPads may be at
it at once. So no file has two writers but
`TuberNotes.json`, which only a change of key rewrites; a file is there before
anything names it; and a change that arrives twice, late or out of order is
one already held.

| Service | How it is reached | What the app can see there |
|---|---|---|
| iCloud Drive | a folder picked in Files, kept by a bookmark | that folder |
| Google Drive | Drive API v3, `drive.file` | files it made |
| Dropbox | HTTP API v2, an app folder | `Apps/TuberNotes` |
| OneDrive | Microsoft Graph, `Files.ReadWrite.AppFolder` | `Apps/TuberNotes`, personal accounts |
| WebDAV | https and a password | the address given |

iCloud Drive goes through a picked folder because an iCloud container of
the app's own needs a paid developer team. The same code reads a container
once there is one: it is a folder.

## The folder

```
TuberNotes.json                                what this is, and its locked key
Devices/<device>                               one iPad's head
Notes/<device>/<scope>.<writer>.<first>.<count>  a pack
Files/<device>/<notebook>.<asset file name>    a picture or a PDF
PDF/<folders>/<name>.pdf                       a copy to read elsewhere
```

`<device>` is the iPad's writer. A **head** is JSON: the iPad's name, its
library's root scope, whether it syncs, and for each scope the last patch
number it held from every writer, the packs it put here, and its assets
with their SHA-256. Its format number is the library version of the app that
wrote it: a sync and a restore stop at one from a later version, whose
patches they could not read, and a backup goes on past it. It is written last and read first. It lists documents
deleted for good, for 30 days, and the settings that are that iPad's own.

`PDF/` is outside all of this. It is written and never read, and two iPads
with copies turned on both write it. An encrypted folder has none: turning
encryption on takes away the copies each iPad put there, at its next run.

## A run

1. The mark in the space is compared with the one in the keychain, which no
   device backup carries to another iPad. If they differ, this library file
   is a copy, and it gets a writer of its own.
2. Heads are read. If this iPad's own says it had sealed more than it has,
   the library went back in time, and it gets a new writer too.
3. When it syncs: libraries that began apart join the one whose root has
   the least identity. Then documents come in, each whole or not at all,
   assets before packs; then the library's own scope, with what its saved
   templates print; then what two trees made of each other is put right; then documents deleted elsewhere go.
4. Settings are merged three ways, a field each.
5. What the folder lacks goes up: assets, packs, then the head, then what no
   head lists is deleted. In a sync, what another iPad already put there is
   not sent again, and is sent if that iPad's backup is removed. The audio of a
   recording deleted here is unlisted, and is not fetched from an iPad that
   still lists it.

A document that is open is passed over, and the app offers to update it.

## Encryption

Optional, one folder at a time, by whoever connects it. A random 256-bit
key seals every file but `TuberNotes.json` with ChaCha20-Poly1305, with the
file's path as associated data. `TuberNotes.json` holds that key twice:
under the passphrase, stretched by PBKDF2-HMAC-SHA256 with 600,000 rounds,
and under a 160-bit recovery key that is shown once. The iPad keeps the key
in its keychain.

The service still sees how many files there are, their sizes, when they
change, and the random identities in their names. It cannot change one
unnoticed. It can hand back an old head, which looks like an iPad that has
not run for a while. A folder that says it is not encrypted is not believed
by an iPad that has its key, until the person agrees.

Turning encryption on replaces what is there. A backup from an iPad that
has not been given the passphrase stays as it was, and is listed as not
encrypted until that iPad has it or someone deletes it; the PDF copies that
iPad made go only when it runs. A service may keep earlier
versions of a file, and those stay readable to it until it drops them.

This is the folder's encryption and not the format's flag bit 0, which is
for a pack passed between people and is still not built.

## Between iPads

With a TuberNotes account the person's other iPads take the folder's place.
`LinkStorage` answers the same four requests, so a run is the same run. `apps/server` is the
server and `crates/link` the connection.

- **List and read.** Every iPad serves the files it would have put in a
  folder: its head, its packs and its assets. A list asks every iPad that
  is open, all at once, since one that isn't takes ten seconds to be given
  up on. A pack or an asset is read from whichever open iPad has it.
- **Write.** The head is kept in the library's space, and is what the others
  read. The rest is in the library already.
- **The mailbox.** After a run the iPad leaves on the server what some other
  one lacks, going by the last head it had from it: its own packs, and
  another iPad's if that one hasn't left them. Then its head, saying which
  packs are there, sealed like them with the shared key. It takes away what
  every iPad has. The server drops a file after 14 days and holds 50 MB a
  person. Assets don't go there, so a notebook with a new picture or PDF
  waits until both iPads are open. One never synced gets the library from
  another iPad.
- **Going back in time.** The head goes back with the library, so step 2
  above also asks what the other heads, and this iPad's own letter in the
  mailbox, have from its writer.

**Signing in** gives the iPad a token and puts its key on the account. The key of
the connection, the token and the key the iPads share are in the keychain.
The first iPad makes the shared key. A new one asks one that has it, both
show six digits, and it is sent once both persons' yes is in. The digits are
drawn after each side has committed to its part, so nobody in between, the
server included, can choose them.

A removed iPad is refused by the others from their next run on, and by the
server at once. It keeps the shared key, so what it could still read is a
sealed file somebody else handed it. The key isn't changed.

**While the app is in front** a run a minute tells the server this iPad is
open and where. Going to the background it says it isn't, and the link closes
after the last run.

`TN_SITE` in `Local.xcconfig` is the server's host. Without it TuberNotes
isn't available in Backup & sync.

## Registering the app

Three services want to know the app before anyone can sign in. Registering
is free and gives an identifier, not a secret, which goes in
`Local.xcconfig`.

- **Google**, `TN_GOOGLE_CLIENT_ID`. In Google Cloud's console make a
  project, turn on the Google Drive API, set up the consent screen with the
  `drive.file` scope, and make an OAuth client of type iOS with the app's
  bundle identifier. The value ends in `.apps.googleusercontent.com`.
- **Dropbox**, `TN_DROPBOX_APP_KEY`. In the App Console make an app with
  scoped access and an app folder; allow `files.content.read`,
  `files.content.write` and `files.metadata.read`; allow public clients
  (PKCE); and add the redirect `db-<app key>://2/token`. The value is the
  app key.
- **Microsoft**, `TN_MICROSOFT_CLIENT_ID`. In Entra's app registrations make
  an app for personal Microsoft accounts, add the iOS platform with the
  app's bundle identifier, whose redirect is `msauth.<bundle id>://auth`,
  and add the delegated permission `Files.ReadWrite.AppFolder`. The value
  is the application ID.
