# Pips

Pips is an offline macOS player for music files you already have. It draws its titles, icons and sliders as white dots on black.
It reads your music files and never copies, moves, retags or deletes them.

**Private by design.** Pips collects no data and never connects to the internet. It only looks in the folders and files you add,
and it never changes your music. macOS may ask you to allow folder access again after an update.

## Download

**[Download Pips.zip](https://github.com/mingeun-shin/pips/releases/latest/download/Pips.zip)**

You need macOS 14 or later. Pips runs on Apple silicon and Intel Macs.

1. Double-click `Pips.zip` to unzip it, then drag Pips into your Applications folder.
2. Open Pips. macOS says that it cannot verify the app, because Pips is not registered with Apple. Click **Done**.
3. Open **System Settings > Privacy & Security** and scroll down to the message about Pips. Click **Open Anyway** and confirm.
4. In Pips, click **+ Add folder** and choose a folder of music. If macOS asks for access to the folder, click **Allow**.
5. Double-click a song to play it.

You only do steps 2 and 3 once for each version you download.

## Add and remove music

Drop folders or files onto the window, or use the File menu. Pips plays MP3, M4A (AAC and Apple Lossless), FLAC, WAV and AIFF files.
Pips looks for new and changed files in your folders each time you open it. Press ⌘R to check again while it is open.

To remove a folder, choose it under **File > Remove Folder**. To remove a song that you added by itself, right-click it and choose
**Remove from Library**. A song inside an added folder can only be removed with its folder. Pips takes removed songs out of the
library and the queue, and leaves the files on your Mac.

If you move or delete files yourself, their songs stay in the list as `file missing`. Choose **File > Remove Missing Songs** to clear them out.
Songs in an offline folder or on an unplugged drive are kept.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| Space | Play or pause |
| Return | Play the selected song or open the selected folder |
| S | Turn shuffle on or off |
| R | Change repeat: off, all, one |
| / or ⌘F | Search |
| ⌥↑ and ⌥↓ | Select the first or last row |
| ⌃N and ⌃P | Next and previous row, the same as ↓ and ↑ |
| Escape | Clear the search |
| ⌘→ and ⌘← | Next and previous |
| ⌘↑ and ⌘↓ | Volume up and down |
| ⌘Return | Play the selection next |
| ⌘E | Add the selection to the queue |
| Delete | Remove the selection from Up Next |
| ⌘1, ⌘2 and ⌘3 | Show Library, Up Next or Folders |
| → and ← | Open the selected folder, or go back |
| ⌘O | Add a folder |
| ⇧⌘O | Add files |
| ⌘R | Rescan |

## Playback

The music keeps playing when you close the window. Click the Dock icon to reopen it. Press ⌘Q to quit.
Pips remembers the queue, the song and your place in it. It opens paused, so press Space to continue.
It saves the queue when you quit and each time a song starts. A queue of more than 10,000 songs is saved only when you quit.

Drag songs in Up Next to change their order. Select several songs to move them together.

When you turn shuffle on, the current song keeps playing and Pips shuffles the rest of the queue after it.
When you turn shuffle off, the queue returns to its original order.

The seek bar shows how loud the song is from start to end. Click or drag to jump to any part. It appears a moment after a song starts,
and a song restored from last time shows a plain line until you press Play.

Repeat all starts the queue again after the last song. With shuffle on, each lap gets a new order.
Repeat one plays the same song until you change it.

Songs follow each other without a gap. A label under the time shows the bit depth and sample rate of a lossless file (`FLAC 24/192`)
or the bitrate of any other file (`MP3 320K`). Pips does not change your Mac's output sample rate to match the file.

## Folders

The Folders tab shows your music the way it is arranged in Finder, in the same name order. A folder of songs works like a playlist:
add, remove or rename files in Finder, and Pips picks up the changes the next time it opens or when you press ⌘R.

Double-click a folder to open it. Pips remembers your place in each folder until you quit. Double-click a song to play it and the songs next to it. **PLAY ALL** plays the open folder and
everything in its subfolders. Right-click a folder to play it, play it next or add it to the queue.
Songs that you added one by one are listed under your added folders.

## Search

Search matches the start of words in the title, artist and album. Japanese and Chinese text has no spaces, so Pips treats
each run of characters as one word. Search for it from its first character.

## Build from source

You need Xcode.

    git clone https://github.com/mingeun-shin/pips.git
    cd pips
    ./build.sh             # creates build/Pips.app
    open build/Pips.app

Quit Pips before you open a new build. macOS may ask for folder access again after a rebuild. To avoid that, set `SIGN_ID` to your
signing identity.

    swift test                     # runs the tests
    SNAPSHOT_DIR=/tmp swift test   # also saves pictures of the window
    ./build.sh zip                 # creates build/Pips.zip for Apple silicon and Intel

Colors, fonts, row height and the single-key shortcuts are in `Sources/Pips/PlayerDefaults.swift`. Edit the file, then run `./build.sh`.

Pips stores its library in `~/Library/Application Support/Pips`. Set `PIPS_DATA` to use a different folder.

## Measurements

I took these on 28 December 2026 on an M1 Pro with 16 GB of memory, running macOS 27.0.1. Pips was a release build.
I measured the idle memory and app size of Pips again on 29 December 2026, for version 0.4.
Memory is the physical footprint that the macOS `footprint` command reports, added up across all of an app's processes.
The app size is for a build made on that Mac. The download is larger because it also contains the Intel version.

### Idle memory compared with other apps

Each app was open with nothing playing. Each number is the median of three launches, measured 25 seconds after opening.

| | Pips | Apple Music 1.7 | Spotify 1.3.14 |
| --- | ---: | ---: | ---: |
| Memory | 23 MB | 102 MB | 863 MB |
| App size | 912 KB | 65 MB | 438 MB |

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

## Copyright

Copyright 2026 mingeun-shin. All rights reserved. Pips is free to download and use.
