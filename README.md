# Bitewing

**Listen to music while you read in KOReader on your handheld.**

Bitewing is a [KOReader](https://github.com/koreader/koreader) plugin that adds
a music player as a new tab in KOReader's top menu. It's made for the
**Anbernic RG34XXSP** running **[Knulli](https://knulli.org)** with KOReader from
**[PortMaster](https://portmaster.games)**. You no longer have to close your book
to change the song.

![Bitewing in KOReader: reading with music, the music panel, the Music tab and the music browser](docs/screenshots/overview.png)

## Features

- **A Music tab in KOReader's top menu**, built entirely from KOReader's own
  menus, lists and dialogs, so it looks like part of KOReader.
- **Shoulder buttons control music anywhere in KOReader:**
  L1 previous · R1 next · R2 play/pause · L2 music panel. You can remap them.
- **Music panel** with previous / play / next, volume, shuffle and repeat.
- **Music browser** that works like KOReader's file browser. Folders are
  albums. You can play or shuffle any folder, start from any song, or open
  `.m3u` / `.pls` playlists.
- **Up next**: see the queue and jump to any song.
- **Picks up where you left off**: same song, same spot, the next time you
  press play.
- **Nothing in KOReader is lost.** The D-pad still turns pages and now also
  moves left/right between buttons, which the shoulder buttons used to do.
- **One-step install** from the Ports menu, and a one-step uninstaller that
  restores everything.
- Plays MP3, FLAC, OGG, Opus, M4A/AAC, WAV and more, using the `mpv` player
  that ships with Knulli.

## Install

You need Knulli with **KOReader installed from PortMaster**.

1. Download **`Bitewing-*.zip`** from the
   [latest release](https://github.com/RishabhWDB/bitewing/releases/latest)
   and unzip it.
2. Copy **`Install Bitewing.sh`** and the **`bitewing.koplugin`** folder into
   the `ports` folder on your SD card (`/userdata/roms/ports`).
3. Copy your songs into the `music` folder (`/userdata/music`). Each folder in
   there shows up as an album.
4. On the handheld, open **Ports → Install Bitewing**. It takes a few seconds
   and removes itself from the Ports list when it's done.
5. Open KOReader. A welcome message shows the buttons.

> If you update KOReader through PortMaster, run the installer again. Updates
> replace KOReader's plugin folder and button mapping.

## Buttons

| Button | In Bitewing |
| --- | --- |
| **L1** | Previous song (or back to the start of the current song if it's been playing for more than 3 seconds) |
| **R1** | Next song |
| **R2** | Play / pause |
| **L2** | Show / hide the music panel |
| **Start** | KOReader's top menu (the Music tab is the music-note icon) |

The shoulder buttons work anywhere in KOReader: in a book, in the file
browser, and over menus. A small popup shows the song name each time. To
change what a button does, go to **Music tab → Music settings → Shoulder
buttons**.

All other buttons do what they did before:

| Button | In KOReader |
| --- | --- |
| **D-pad up / down** | Move up and down |
| **D-pad left / right** | Turn pages in books and lists. Moves left/right where a row has more than one choice (dialog buttons, the top-menu tabs, the keyboard) |
| **A** | Select |
| **Select** | Back |

## Screenshots

All screenshots are from the real KOReader (v2026.07.1) at the RG34XXSP's
720×480 resolution. The music in them is generated test tones with made-up
names.

| | |
| --- | --- |
| ![Welcome message](docs/screenshots/welcome.png) | ![Reading with the song-name popup](docs/screenshots/reading.png) |
| First run: a short welcome explains the buttons. | Press R1 or R2 while reading: a popup shows the song. |
| ![Music panel](docs/screenshots/music-panel.png) | ![Music tab](docs/screenshots/music-tab.png) |
| L2 opens the music panel. | The Music tab in KOReader's top menu. |
| ![Music browser](docs/screenshots/browse.png) | ![An album](docs/screenshots/album.png) |
| Browse music: folders are albums. | Pick a song, or play or shuffle the folder. |
| ![Up next](docs/screenshots/up-next.png) | ![Music settings](docs/screenshots/settings.png) |
| Up next: the queue. | Music settings. |
| ![Shoulder button settings](docs/screenshots/shoulder-buttons.png) | |
| Choose what each shoulder button does. | |

## How it works

- **Playback**: Bitewing starts Knulli's `mpv` as a hidden, audio-only player
  and controls it through mpv's IPC socket, using LuaJIT's FFI, so it needs
  no extra libraries. A small watchdog stops mpv as soon as KOReader closes
  or crashes.
- **Buttons**: PortMaster runs KOReader with `gptokeyb`, which turns gamepad
  buttons into keyboard keys using `koreader.gptk`. By default L1/L2 and R1/R2
  send Left/Right, the same page turns as the D-pad. The installer makes them
  send F8–F11 instead, and keeps the original as `koreader.gptk.before-bitewing`.
  Bitewing handles F8–F11 before KOReader sees them. When the highlighted row
  has more than one choice, it turns D-pad left/right into Left/Right so
  sideways navigation still works.
- **Tab**: the plugin adds its own entry to KOReader's top-menu tab list, so
  it appears as a regular tab in both the reader and the file browser.

| File | What it does |
| --- | --- |
| [`bitewing.koplugin/main.lua`](bitewing.koplugin/main.lua) | Music tab, music panel, browser, queue, buttons, settings |
| [`bitewing.koplugin/bitewing_mpvipc.lua`](bitewing.koplugin/bitewing_mpvipc.lua) | mpv JSON-IPC client (LuaJIT FFI) |
| [`bitewing.koplugin/bitewing_library.lua`](bitewing.koplugin/bitewing_library.lua) | Folders, playlists, natural sorting |
| [`bitewing.koplugin/mpv-launch.sh`](bitewing.koplugin/mpv-launch.sh) | Starts mpv and stops it when KOReader exits |
| [`Install Bitewing.sh`](Install%20Bitewing.sh) | Installer (plugin, tab icon, button mapping, music folder) |
| [`extras/Uninstall Bitewing.sh`](extras/Uninstall%20Bitewing.sh) | Uninstaller (removes the plugin, restores the button mapping) |

## Uninstall

Copy `extras/Uninstall Bitewing.sh` into `ports` and run it from **Ports**. It
removes the plugin and puts the original button mapping back.

## Troubleshooting

- **"Could not start the music player"**: Bitewing uses Knulli's built-in
  `mpv`. If the message says mpv is missing, update Knulli. mpv's log is at
  `/tmp/bitewing.log`.
- **Shoulder buttons still turn pages**: run **Install Bitewing** again. Check
  that `/userdata/roms/ports/koreader/koreader.gptk` contains `l1 = f8`.
- **No music found**: put songs in `/userdata/music`, or pick another folder
  in **Music settings → Music folder**.
- **Installer log**: `/userdata/system/logs/bitewing-install.log`.

## Development

Both scripts need Docker.

```bash
./tests/run.sh
```

This runs the plugin against a real mpv, with KOReader's real menu code. It
covers playback, the menus, the shoulder buttons and D-pad behaviour, the
watchdog, and the installer and uninstaller against PortMaster's real
`koreader.gptk`.

```bash
./tools/screenshots/take.sh
```

This runs the official KOReader Linux build with Bitewing on a virtual
720×480 screen, walks through the UI and saves the screenshots above to
`docs/screenshots/`.

## Status

Bitewing has been tested in the real KOReader desktop build (v2026.07.1) and
in the test suite above, but **not yet on a physical RG34XXSP**. If you try
it, please [open an issue](https://github.com/RishabhWDB/bitewing/issues) to
say how it went.

Other Knulli/PortMaster handhelds with shoulder buttons should work the same
way, but they haven't been tested.

## License

[AGPL-3.0](LICENSE), the same as KOReader.

Bitewing isn't affiliated with KOReader, Anbernic, Knulli or PortMaster.
Thanks to all of them, and to [mpv](https://mpv.io).
