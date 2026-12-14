# Bitewing

[![Tests](https://github.com/RishabhWDB/bitewing/actions/workflows/tests.yml/badge.svg)](https://github.com/RishabhWDB/bitewing/actions/workflows/tests.yml)

**Listen to music while you read in KOReader on your handheld.**

Bitewing is a [KOReader](https://github.com/koreader/koreader) plugin that adds
a music player as a new tab in KOReader's top menu. It was made for the
**Anbernic RG34XXSP** running **[Knulli](https://knulli.org)**, and it works on
any handheld that runs KOReader from **[PortMaster](https://portmaster.games)**
(see [Supported systems](#supported-systems)). You no longer have to close
your book to change the song.

![Bitewing in KOReader: reading with music, the music panel, the Music tab and the album list](docs/screenshots/overview.png)

## Features

- **A Music tab in KOReader's top menu**, built entirely from KOReader's own
  menus, lists and dialogs, so it looks like part of KOReader.
- **Shoulder buttons control music anywhere in KOReader:**
  L1 previous · R1 next · R2 play/pause · L2 music panel. You can remap them.
- **Music panel** with previous / play / next, volume, shuffle and repeat.
- **Albums from your folders.** Put each album in its own folder under
  `Music/Albums`. Each album plays as a playlist, in file-name order. Song
  and album names come from the file and folder names. Tags are only used
  when a file name says nothing, like `Track 01.mp3`. An album split into
  `CD1` / `CD2` folders counts as one album.
- **Shuffle that undoes cleanly.** "Shuffle album" turns Shuffle on and
  "Play album" turns it off, so the panel always shows what's happening.
  Turning Shuffle off puts the songs back in album order.
- **Close the lid and keep listening.** The screen turns off and the music
  keeps playing, and the device stays awake. The shoulder buttons still work
  with the lid shut; press L2 twice to lock them (in a bag or pocket), twice
  again to unlock. A beep says which: falling tones locked, rising tones
  unlocked. Open the
  lid and the screen comes back. With nothing playing, the lid suspends the
  device as usual. With a TV plugged in (HDMI), closing the lid only turns
  the built-in screen off.
- **Headphone-friendly.** Sound goes through the system's own audio (PipeWire
  or PulseAudio, else ALSA), so
  plugging in headphones switches over automatically and the volume buttons
  work. Pulling the headphones out pauses the music instead of blasting it
  from the speaker.
- **Folder browser** for anything else, including `.m3u` / `.pls` playlists.
- **Up next**: see the queue and jump to any song.
- **Picks up where you left off**: same song, same spot, the next time you
  press play. Changed Shuffle in the meantime? Resume follows it.
- **Tidier buttons in KOReader.** The D-pad moves in every direction
  everywhere (the library, menus, dialogs) and still turns pages in books.
  B selects and A goes back.
- **One-step install** from the Ports menu, and a one-step uninstaller that
  restores everything.
- Plays MP3, FLAC, OGG, Opus, M4A/AAC, WAV and more, using the `mpv` player
  that ships with Knulli, ROCKNIX and most handheld systems.

## Install

You need **KOReader installed from PortMaster**. The instructions use
Knulli's folders; see [Supported systems](#supported-systems) for the others.

1. Download **`Bitewing-*.zip`** from the
   [Releases page](https://github.com/RishabhWDB/bitewing/releases)
   and unzip it.
2. Copy **`Install Bitewing.sh`** and the **`bitewing.koplugin`** folder into
   the `ports` folder on your SD card (`/userdata/roms/ports` on Knulli), the
   one KOReader's own `koreader` folder is in.
3. Copy your music into the `music` folder (`/userdata/music` on Knulli), one
   folder per album. The installer creates it and tells you where it is:

   ```
   music/
   └── Albums/
       ├── Night Drive/
       │   ├── 01 City Lights.mp3
       │   └── 02 Late Exit.mp3
       └── Quiet Hours/
           └── 01 Morning Tea.flac
   ```

   Already have your music somewhere else? Pick that folder in **Music
   settings → Music folder**. Bitewing looks for an `Albums` folder inside it
   (any capitalisation). Without one, every folder that has songs counts as
   an album.
4. On the handheld, open **Ports → Install Bitewing**. It takes a few seconds
   and removes itself from the Ports list when it's done.
5. Open KOReader. A welcome message shows the buttons.

> If you update KOReader through PortMaster, run the installer again. Updates
> replace KOReader's plugin folder and button mapping.

## Supported systems

There is one Bitewing for every system. It finds out what it's running on
and uses what's there, so nothing is lost on the RG34XXSP and nothing
breaks elsewhere.

| System | Ports folder | Music folder | Lid & auto-sleep |
| --- | --- | --- | --- |
| **Knulli**, Batocera | `/userdata/roms/ports` | `/userdata/music` | Yes, through Knulli's lid setting and battery saver |
| **ROCKNIX** | `/storage/roms/ports` (or `/roms/ports`) | `/storage/roms/music` | Yes, through systemd (logind) |
| **ArkOS**, AmberELEC | `/roms/ports` (`/roms2/ports` with two cards) | `/roms/music` (`/roms2/music`) | Lid left to the system |
| **muOS** | `/mnt/mmc/ports` (or `/mnt/sdcard/ports`) | `/mnt/mmc/music` | Lid left to the system |
| **TrimUI** | `/mnt/SDCARD/Data/ports` | `/mnt/SDCARD/Data/music` | Lid left to the system |
| **spruce** | `/mnt/SDCARD/Roms/ports` | `/mnt/SDCARD/Roms/music` | Lid left to the system |

- The **music folder** is a `music` folder next to the ports folder. If you
  already have one called `Music` or `MUSIC` there, Bitewing uses that.
- **Everything else** (the Music tab, the panel, albums, shoulder buttons,
  headphone pause, resume) works the same everywhere.
- **Lid**: on Knulli/Batocera and on systemd systems such as ROCKNIX, music
  keeps playing with the lid shut and the screen turns off. Elsewhere the
  system does what it always does when the lid closes (usually sleep), and
  the setting is greyed out.
- **ROCKNIX with "suspend mode" off** uses ROCKNIX's own "fake suspend",
  which mutes the sound and freezes the running app when the lid closes.
  Bitewing can't stop that. ROCKNIX's default suspend mode works as above.
- **mpv** has to be on the system. Knulli and ROCKNIX ship it; the installer
  warns you if it can't find it.
- **Two shoulder buttons only?** Use **Music settings → Shoulder buttons** to
  put play/pause and the music panel on L1/R1.
- PortMaster's KOReader is for 64-bit (aarch64) handhelds, so Bitewing is
  too.

Screen sizes from 480×320 to 1280×720, square ones included, have been
checked with the real KOReader: see
[`docs/screenshots/sizes/`](docs/screenshots/sizes/).

## Buttons

| Button | In Bitewing |
| --- | --- |
| **L1** | Previous song (or back to the start of the current song if it's been playing for more than 3 seconds) |
| **R1** | Next song |
| **R2** | Play / pause |
| **L2** | Show / hide the music panel. With the lid closed: press twice to lock or unlock L1, R1 and R2 (once does nothing) |
| **Lid** | Closed while music plays: screen off, music keeps going. Opened: screen on (and the buttons unlocked) |
| **Start** | KOReader's top menu (the Music tab is the music-note icon) |

The shoulder buttons work anywhere in KOReader: in a book, in the file
browser, and over menus. A small popup shows the song name each time. To
change what a button does, go to **Music tab → Music settings → Shoulder
buttons**.

The installer also tidies up KOReader's other buttons:

| Button | In KOReader |
| --- | --- |
| **D-pad** | Move in every direction: the library, menus, dialogs, the keyboard. In a book, left/right turn pages |
| **B** | Select |
| **A** | Back |
| **Y**, **X**, **Select** | Nothing (Y used to select and Select used to go back) |
| **Start** | KOReader's top menu (unchanged) |

(Before, B and Y selected, Select went back, A did nothing, and the D-pad's
left/right only turned pages, so moving sideways in the library needed the
joystick.)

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
| ![Albums](docs/screenshots/albums.png) | ![An album](docs/screenshots/album.png) |
| Albums: one per folder in `Music/Albums`. | An album: play it, shuffle it, or start from any song. |
| ![Up next](docs/screenshots/up-next.png) | ![Music settings](docs/screenshots/settings.png) |
| Up next: the album you're playing. | Music settings, including the lid and headphone options. |
| ![Shoulder button settings](docs/screenshots/shoulder-buttons.png) | |
| Choose what each shoulder button does. | |

## How it works

- **Playback**: Bitewing starts the system's `mpv` as a hidden, audio-only player
  and controls it through mpv's IPC socket, using LuaJIT's FFI, so it needs
  no extra libraries. A small watchdog stops mpv as soon as KOReader closes
  or crashes.
- **Buttons**: PortMaster runs KOReader with `gptokeyb`, which turns gamepad
  buttons into keyboard keys using `koreader.gptk`. By default L1/L2 and R1/R2
  send Left/Right. The installer makes them send F8–F11 instead (Bitewing
  handles those before KOReader sees them), makes the D-pad's left/right send
  Left/Right instead of KOReader's page keys (F6/F7), B (`a` in gptokeyb, which
  names buttons by position) Enter, A (`b`) Esc, and Y (`x`) and Select
  nothing. The original is kept as `koreader.gptk.before-bitewing`, and the
  uninstaller puts it back.
- **Lid**: Knulli reports the lid as a key press (`KEY_INSERT` when closed,
  `KEY_DELETE` when opened) and normally suspends. While Bitewing's player is
  running, it sets Knulli's lid action (`system.lid`) to `none` and handles
  the lid itself. If music is playing, it calls `batocera-brightness dispoff`
  and `dispon`. If not, it does whatever your lid setting says. The original
  setting is saved in `/userdata/system/.bitewing-lid` and put back when the
  music stops or KOReader exits. If KOReader crashes, the watchdog puts it
  back. On systemd systems (ROCKNIX) Bitewing holds a `systemd-inhibit` lock
  on the lid switch instead, follows logind's `HandleLidSwitch*` settings
  when nothing plays, and turns the screen off through
  `/sys/class/backlight`. The lock ends by itself when KOReader exits. With
  an HDMI screen connected, closing the lid only turns the built-in screen
  off, as Knulli's `lid-control` and logind do.
- **Battery saver**: after 5 minutes with no button presses, Knulli's battery
  saver mutes the sound, then suspends 15 minutes later. While music plays,
  Bitewing keeps a `/var/run/battery-saver/bitewing.pause` file so the
  battery saver waits. On systemd systems it holds an `idle` inhibitor lock
  instead.
- **Headphones**: mpv plays through PipeWire (or PulseAudio, else ALSA), the
  same as games, so
  the system handles switching between speaker, headphones, HDMI and
  Bluetooth. Bitewing listens for the kernel's headphone-jack event
  (`SW_HEADPHONE_INSERT`) and pauses when headphones are pulled out.
- **Resume**: the queue is saved in KOReader's `settings/bitewing-queue.lua`
  when it changes, and the song and spot in `settings/bitewing.lua` when
  they change (never while paused), so the SD card isn't written to every
  few seconds.
- **Tab**: the plugin adds its own entry to KOReader's top-menu tab list, so
  it appears as a regular tab in both the reader and the file browser.

| File | What it does |
| --- | --- |
| [`bitewing.koplugin/main.lua`](bitewing.koplugin/main.lua) | Music tab, music panel, browser, queue, buttons, settings |
| [`bitewing.koplugin/bitewing_mpvipc.lua`](bitewing.koplugin/bitewing_mpvipc.lua) | mpv JSON-IPC client (LuaJIT FFI) |
| [`bitewing.koplugin/bitewing_library.lua`](bitewing.koplugin/bitewing_library.lua) | Albums, folders, playlists, song names, natural sorting |
| [`bitewing.koplugin/bitewing_device.lua`](bitewing.koplugin/bitewing_device.lua) | Lid, headphone jack and auto-sleep (Knulli, systemd, or neither) |
| [`bitewing.koplugin/mpv-launch.sh`](bitewing.koplugin/mpv-launch.sh) | Starts mpv on PipeWire and stops it when KOReader exits; cleans up after a crash |
| [`Install Bitewing.sh`](Install%20Bitewing.sh) | Installer (plugin, tab icon, button mapping, music folder) |
| [`extras/Uninstall Bitewing.sh`](extras/Uninstall%20Bitewing.sh) | Uninstaller (removes the plugin, restores the button mapping) |

## Uninstall

Copy `extras/Uninstall Bitewing.sh` into your ports folder and run it from
**Ports**. It
removes the plugin and puts the original button mapping back.

## Troubleshooting

- **"Could not start the music player"**: Bitewing uses the system's
  built-in `mpv`. If the message says mpv is missing, update your system or
  install mpv. Otherwise the message ends with mpv's own error. It's also in
  KOReader's log, `koreader/log.txt` in your ports folder, so you can read
  it on a computer (please include it if you open an issue).
- **Shoulder buttons still turn pages**: run **Install Bitewing** again. Check
  that `koreader/koreader.gptk` in your ports folder contains `l1 = f8`.
- **No music found**: put albums in `music/Albums` (the installer says where),
  or pick another
  folder in **Music settings → Music folder**.
- **Closing the lid suspends even while music plays**: check that **Music
  settings → Keep playing when the lid is closed** is on. If it still
  happens, please open an issue. Your system may report the lid differently.
  Outside Knulli/Batocera and systemd systems the lid is left to the system
  (see [Supported systems](#supported-systems)).
- **No sound in headphones**: try the volume buttons first. They control
  the system volume, which is separate from Bitewing's own volume. mpv's
  log is at `/tmp/bitewing.log`.
- **Music is quieter than games**: Bitewing's own volume goes up to 150%
  (above 100% it amplifies; very loud songs can distort near the top). It
  also sets its sound's PipeWire volume to 100% each time it starts, and
  notes what it found in `koreader/log.txt` in your ports folder (search
  for "stream volume").
- **"Press F2 to resume" after a while**: that's KOReader's own
  autosuspend (after 15 minutes without a button press). Bitewing keeps it
  waiting while music plays; with nothing playing it still happens. You can
  change it in KOReader's settings (**Device → Autosuspend timeout**).
- **Installer log**: `/userdata/system/logs/bitewing-install.log` on Knulli,
  otherwise `bitewing-install.log` next to the installer.

## Development

Both scripts need Docker.

```bash
./tests/run.sh
```

This runs the plugin against a real mpv, with KOReader's real menu code. It
covers playback, albums and song naming, the menus, the shoulder buttons and
D-pad behaviour, the lid and headphone handling (with simulated input
events, on Knulli and on a systemd system), the watchdog and crash cleanup,
the audio-socket lookup (Knulli and ROCKNIX), and the installer and
uninstaller against PortMaster's real `koreader.gptk` on simulated SD cards
laid out like Knulli, ROCKNIX, ArkOS, muOS, TrimUI and spruce.
The same tests run on GitHub for every push and pull request
([Tests workflow](.github/workflows/tests.yml)).

```bash
./tools/screenshots/take.sh
```

This runs the official KOReader Linux build with Bitewing on a virtual
720×480 screen, walks through the UI and saves the screenshots above to
`docs/screenshots/`. `./tools/screenshots/take.sh sizes` does the same at
other handhelds' screen sizes, using buttons only.

## Status

Bitewing runs on a **real RG34XXSP** with Knulli and PortMaster's KOReader
(v2025.04): music plays, the lists work with the D-pad, and closing the lid
keeps the music going with the screen off. The headphone pause has only been
tested with simulated events so far. It's also tested in the real KOReader
desktop builds (v2026.07.1 and v2025.08) and in the test suite above. If you
try it, please [open an issue](https://github.com/RishabhWDB/bitewing/issues)
to say how it went.

Other systems have been tested the same way (simulated SD cards and
simulated lid events), not on real devices yet.

See [CHANGELOG.md](CHANGELOG.md) for what changed in each version.

## License

[AGPL-3.0](LICENSE), the same as KOReader.

Bitewing isn't affiliated with KOReader, Anbernic, Knulli or PortMaster.
Thanks to all of them, and to [mpv](https://mpv.io).
