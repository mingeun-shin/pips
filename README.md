# Pips

A small, offline macOS player for music files you already have. White dots on black, no album art, no accounts.
Files are only ever read. Nothing is copied, moved, tagged or deleted.

## Build

Needs Xcode (macOS 14 or later).

    ./build.sh                     # creates build/Pips.app
    swift test                     # runs the tests
    SNAPSHOT_DIR=/tmp swift test   # also saves pictures of the window

macOS may ask for folder access again after a rebuild. Setting `SIGN_ID` to your signing identity avoids that.

## Use

| Key | Action |
| --- | --- |
| Space | Play or pause |
| Return | Play the selected row |
| S | Shuffle on or off, without interrupting the song |
| / or ⌘F | Search. Escape clears it |
| ⌘→ ⌘← | Next, previous |
| ⌘↑ ⌘↓ | Volume |
| ⌘Return, ⌘E | Play next, add to queue |
| Delete | Remove from Up Next |
| ⌘1 ⌘2 | Library, Up Next |
| ⌘O, ⇧⌘O, ⌘R | Add folder, add files, rescan |

Closing the window keeps the music playing. Click the Dock icon to reopen it. ⌘Q quits.

Turning shuffle on keeps the current song and shuffles everything else after it. Turning it off returns to the normal order.

**Formats:** MP3, M4A (AAC and Apple Lossless), FLAC, WAV, AIFF.

**Search** matches the start of words in the title, artist and album. Japanese and Chinese have no spaces, so a run of
characters counts as one word and must be searched from its beginning.

## Customize

Colours, fonts, row height and shortcuts are in `Sources/Pips/PlayerDefaults.swift`. Edit, then run `./build.sh`.

The library is stored in `~/Library/Application Support/Pips`. Set `PIPS_DATA` to use a different folder for experiments.

## Measured

Apple silicon, macOS 27.0.1, release build, single runs of under a minute, 28 December 2026. Memory is physical footprint from `footprint`.

| | 108 real MP3s | 100,000 synthetic tracks |
| --- | --- | --- |
| Playing, window open | 35 MB | 30 MB |
| Playing, window closed | 31 MB | 26 MB |

- Search at 100,000 tracks: 95th percentile about 20 ms.
- CPU with the window closed: 1.24%, against 1.28% for a bare AVPlayer on the same MP3.
- Not measured: Spotify or other players, hour-long sessions, energy use.
