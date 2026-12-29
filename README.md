# Pips

Pips is an offline macOS player for music files you already have. It draws its titles, icons and sliders as white dots on black.
It reads your music files and never copies, moves, retags or deletes them.

## Run

You need Xcode and macOS 14 or later.

    git clone https://github.com/mingeun-shin/pips.git
    cd pips
    ./build.sh             # creates build/Pips.app
    open build/Pips.app

The first time, click **+ Add folder** and choose a folder of music. Double-click a song to play it.

To keep Pips, drag `build/Pips.app` into your Applications folder. After that, open it like any other app.

macOS may ask for folder access again after a rebuild. To avoid that, set `SIGN_ID` to your signing identity.

## Test

    swift test                     # runs the tests
    SNAPSHOT_DIR=/tmp swift test   # also saves pictures of the window

## Use

| Key | Action |
| --- | --- |
| Space | Play or pause |
| Return | Play the selected row |
| S | Turn shuffle on or off |
| R | Change repeat: off, all, one |
| / or ⌘F | Search |
| Escape | Clear the search |
| ⌘→ and ⌘← | Next and previous |
| ⌘↑ and ⌘↓ | Volume up and down |
| ⌘Return | Play the selection next |
| ⌘E | Add the selection to the queue |
| Delete | Remove the selection from Up Next |
| ⌘1 and ⌘2 | Show Library or Up Next |
| ⌘O | Add a folder |
| ⇧⌘O | Add files |
| ⌘R | Rescan |

The music keeps playing when you close the window. Click the Dock icon to reopen it. Press ⌘Q to quit.

When you turn shuffle on, the current song keeps playing and Pips shuffles the rest of the queue after it.
When you turn shuffle off, the queue returns to its original order.

Repeat all starts the queue again after the last song. With shuffle on, each lap gets a new order. Repeat one plays the same song until you change it.

When you quit, Pips remembers the queue, the song and your place in it. It opens paused, so press Space to continue.

Pips plays MP3, M4A (AAC and Apple Lossless), FLAC, WAV and AIFF files.
Songs follow each other without a gap. While a song plays, a small label shows its quality: bit depth and sample rate for
lossless files (`FLAC 24/192`), bitrate for the rest (`MP3 320K`).

Pips plays through your Mac's current output settings. It does not change the output's sample rate to match the file.

Search matches the start of words in the title, artist and album. Japanese and Chinese text has no spaces, so Pips treats
each run of characters as one word. Search for it from its first character.

## Customize

Colors, fonts, row height and the single-key shortcuts are in `Sources/Pips/PlayerDefaults.swift`. Edit the file, then run `./build.sh`.

To add music, drop folders or files onto the window, or use the File menu.

To remove a folder from the library, choose it under File > Remove Folder. Its songs also leave the queue. Your music files are not touched.
To remove a song you added by itself, right-click it and choose Remove from Library. A song inside an added folder can only be removed with its folder.

Pips stores its library in `~/Library/Application Support/Pips`. Set `PIPS_DATA` to use a different folder.

## Measurements

I took these on 28 December 2026 on an M1 Pro with 16 GB of memory, running macOS 27.0.1. Pips was a release build.
Memory is the physical footprint that the macOS `footprint` command reports, added up across all of an app's processes.

### Idle memory compared with other apps

Each app was open with nothing playing. Each number is the median of three launches, measured 25 seconds after opening.

| | Pips | Apple Music 1.7 | Spotify 1.3.14 |
| --- | ---: | ---: | ---: |
| Memory | 22 MB | 102 MB | 863 MB |
| App size | 776 KB | 65 MB | 438 MB |

Spotify also streams music, which Pips does not do. I did not measure the other apps during playback.

### Pips on its own

| Measure | Result | Method |
| --- | ---: | --- |
| Memory while playing, window open | 39 MB | median of 3 runs, 108 MP3s |
| Memory while playing, window closed | 32 MB | median of 3 runs, 108 MP3s |
| Memory while playing, 100,000 tracks, window open | 39 MB | 2 runs, synthetic library |
| Search across 100,000 tracks | 23 ms | 95th percentile of 100 queries, synthetic library |
| Launch to window | 0.6 s | median of 5 runs, slowest 0.6 s |
| Import of 108 MP3s | 0.2 s | median of 5 runs, slowest 0.8 s |
| CPU while playing, window closed | 1.1% of one core | median of 3 runs of 25 seconds |

The playback numbers come from a small test program that runs the same code as the app. A bare AVPlayer used 0.97% of one core on the same MP3. I have not measured battery use or sessions longer than a minute.
