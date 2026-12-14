# Changelog

All notable changes to Bitewing. Each version is also on the
[Releases page](https://github.com/RishabhWDB/bitewing/releases).

## v0.3.4 (2026-12-14)

Tidier buttons in KOReader, and the music panel highlight, both tried on
the RG34XXSP. Run **Install Bitewing** again to get the new buttons.

### Fixed

- **KOReader's buttons.** On PortMaster, B and Y selected, Select went
  back (and could quit), A did nothing, and the D-pad's left/right only
  turned pages, so moving sideways in the library needed the joystick. The
  installer now sets them up as: D-pad moves in every direction everywhere
  (and still turns pages in books), B selects, A goes back, Y and Select do
  nothing. Start is unchanged. Run **Install Bitewing** again to get this.
  Bitewing's "D-pad left/right also moves between buttons" setting is gone:
  the D-pad does that by itself now.
- **Music panel highlight.** With the D-pad in the music panel (L2),
  Previous stayed highlighted wherever you went, and the button you moved
  to lost its highlight after a second. KOReader's button grid highlights
  its first button while it's built, and the panel (redrawn every second
  for the time) never cleared it. Now only the selected button is
  highlighted, Play/Pause when the panel opens, and it stays put.

## v0.3.3 (2026-12-14)

Asked for after using v0.3.2 on the RG34XXSP, and tried there: louder
music, no falling asleep with the lid closed, and a lock for the shoulder
buttons.

### Added

- **Lock the shoulder buttons with the lid closed.** Press L2 twice to lock
  L1, R1 and R2 (so a bag or pocket can't change the music), twice again to
  unlock. A short beep says which (two falling tones: locked; two rising:
  unlocked), since the screen is off. Opening the lid unlocks them. With the
  lid closed, a single L2 press does nothing.
- **Louder.** Bitewing's volume goes up to 150% (mpv amplifies above 100%).

### Fixed

- **The device "fell asleep" with the lid closed after a while, showing
  "Press F2 to resume".** KOReader's own autosuspend kicked in after 15
  minutes without a button press (on PortMaster, its suspend only shows the
  screensaver, with a reminder meant for keyboards). Bitewing now keeps it
  waiting while music plays.
- **Quieter than games at the same system volume.** PipeWire keeps a
  separate volume for each app's sound and may give Bitewing's less than
  100%. Bitewing now puts it back to 100% when it starts (not when sound
  goes straight to ALSA, where that would be the system volume), and writes
  what it found to KOReader's log.
- **Play could start the first song instead of the one you left off on**
  (or the one you picked). mpv answers Bitewing a moment before it has
  finished starting up, and on a slow device with mpv's Lua scripts it
  then went back to song 1. Bitewing now checks that mpv really plays the
  chosen song, and tells it again if not. Knulli's mpv has no Lua scripts,
  so the RG34XXSP was probably not affected.

### Development

- The tests run on GitHub for every push and pull request, and include an
  mpv that is slow to start.

## v0.3.2 (2026-12-11)

The first version tried on a real RG34XXSP (Knulli, with PortMaster's
KOReader v2025.04). These are the problems found there.

### Fixed

- **No music on Knulli: "Could not start the music player".** Knulli's
  mpv is built without Lua scripting, and quit at once on an option
  (`--ytdl=no`) that only exists with Lua. Bitewing also told mpv to stay
  quiet, so the message didn't say why. That option is gone, and if mpv
  ever won't start, the message now ends with mpv's own error.
- **Closing the lid stopped the music, and unplugging headphones didn't
  pause.** PortMaster runs KOReader with a helper library (`libcrusty.so`)
  that keeps it from opening input devices, so that KOReader doesn't read
  the gamepad itself. That also kept Bitewing from seeing the lid sensor
  and the headphone jack, so it left the lid to Knulli, which suspended.
  Bitewing now opens just those two devices itself.
- **No highlight while moving with the D-pad** in Albums, Browse folders
  and Up next. KOReader marks the selected row by turning the line under
  it from grey to black, and every row had a grey line under it, so you
  couldn't see which one was selected. The lists now have no line under
  each row, and the selected row gets a thick black line. It shows as soon
  as a list opens.
- **Back went to the top of the list.** Coming back from an album or
  folder now selects the one you opened, on its page.
- **Wrong title after going back.** Coming back from a folder two levels
  down showed the top folder's name. Each list now keeps its own title.

### Development

- The tests now include a stand-in for Knulli's mpv (no Lua), a stand-in
  for PortMaster's `libcrusty.so`, and a stand-in for KOReader's list that
  behaves like the real one. 180 plugin checks, plus the launcher and
  installer tests.

## v0.3.1 (2026-12-11)

A round of bug fixes found by going through all of the code again. Each fix
has its own commit and a test.

### Fixed

- **Resume: skipping right after pressing Play.** Pressing R1 within about 3
  seconds of resuming started the next song at the resumed spot instead of
  0:00. If you had stopped in the last seconds of a song, resuming skipped
  through several songs in a row. Only the resumed song now starts at the
  saved spot.
- **Resume: Shuffle changed while nothing was playing.** Turning Shuffle on or
  off while stopped only changed the setting. Pressing Play then resumed the
  old queue as it was, so the panel said "Shuffle: on" while the album played
  in order, or the reverse. Resume now follows the setting, still from the
  same song at the same spot.
- **Shuffle off after resuming.** Turning Shuffle off after resuming a
  shuffled queue did nothing. It now puts the album back in order, and the
  current song keeps playing.
- **Lid while connected to a TV.** With HDMI plugged in, closing the lid only
  turns the built-in screen off, as Knulli does. Bitewing used to suspend the
  device after a minute paused, or straight away with nothing playing. On
  systemd systems (ROCKNIX), Bitewing now follows logind's
  `HandleLidSwitchDocked` and `HandleLidSwitchExternalPower` settings too.
- **Play right after Stop.** Pressing Play straight after Stop could reach the
  old player while it was still shutting down, and nothing played.
- **Muted after a crash.** With Knulli's lid set to "screen off", closing the
  lid mutes the sound. If KOReader crashed in that state, the sound stayed
  muted. The crash cleanup now unmutes it.
- **ROCKNIX sound.** If PortMaster pointed `XDG_RUNTIME_DIR` somewhere else,
  Bitewing didn't find ROCKNIX's PipeWire socket in `/var/run/0-runtime-dir`.
  mpv then fell back to raw ALSA, so headphone and HDMI switching and the
  volume buttons didn't apply.
- **ROCKNIX lid settings.** logind settings are now read from every folder
  systemd reads (`/usr/lib`, `/usr/local/lib`, `/run`, `/etc`), in
  systemd's order. ROCKNIX's device quirks write theirs to
  `/storage/.config/logind.conf.d`.
- **Lid promises on devices without a lid.** The welcome message and "How to
  use Bitewing" promised that music keeps playing with the lid closed on
  every device. The lid setting's help said "Knulli" everywhere. The lid
  sentence now only shows where Bitewing can handle a lid; elsewhere the
  setting is greyed out.
- **Music folder that is one album.** With "Music folder" set to a single
  album's folder, Albums said "No albums". It now lists that album.
- **Sorting.** Names with numbers longer than 20 digits sorted by their first
  digit. Numbers of any length now sort by size.
- **Folder chooser.** "Music folder" opened at `/` on systems without
  `/userdata` when the music folder didn't exist yet. It now opens at the
  nearest folder above it that exists.
- **Uninstaller** also removes the Music tab's icon.

### Faster, and easier on the SD card

- **Autosave.** Every 20 seconds, even while paused, Bitewing rewrote its
  whole settings file, including the full play queue. KOReader makes a
  backup copy and fsyncs each time. The queue now has its own file,
  `bitewing-queue.lua`, written only when the queue changes. The song and
  spot are written only when they change. A queue saved by v0.3.0 still
  resumes and is moved over on the next save.
- **Browse folders** read every folder in the library just to decide whether
  to show "Play all". On a library of 14,400 songs, that was 2,821 folder reads
  for the top level; now it's 13. The songs are collected only when you press
  "Play all".
- **Albums** read each folder about 2.5 times; now each folder is read once
  per scan.
- **Resuming a big shuffled queue** takes about 0.2 s for 3,000 songs, and
  turning Shuffle off about 0.04 s.
- The lid and headphone check, which runs every 2 seconds, asks mpv for less.

### Development

- New tests for all of the above, including one that checks the launcher
  finds a real PipeWire socket where Knulli and ROCKNIX keep it. 169 plugin
  checks in total.
- The screenshot tool simulates the RG34XXSP's lid, so the README
  screenshots keep showing the lid option.

### Known limitations

- **ROCKNIX with "suspend mode" off** uses ROCKNIX's own "fake suspend". It
  mutes the sound and freezes the running app when the lid closes, and
  Bitewing can't stop that. With ROCKNIX's default suspend mode, the lid
  works as described.

## v0.3.0 (2026-12-10)

Bitewing works on any handheld that runs KOReader from PortMaster, not just
the RG34XXSP. It's still one download that adapts to the system it's on.

- The installer and uninstaller find KOReader on Knulli/Batocera, ROCKNIX,
  ArkOS (one or two SD cards), AmberELEC, muOS, TrimUI, spruce and Miyoo.
- The music folder follows the system: `/userdata/music` on Knulli and
  Batocera, otherwise a `music` folder next to the ports folder.
- Lid and auto-sleep on systemd systems such as ROCKNIX, through
  `systemd-inhibit` and logind's settings. The screen is turned off through
  `/sys/class/backlight` where `batocera-brightness` isn't available.
- Checked with the real KOReader at 480×320, 640×480, 752×560, 720×720 and
  1280×720.

## v0.2.1 (2026-12-10)

- **Lid:** the screen always comes back after the lid puts the device to
  sleep. With Knulli's lid set to "screen off", starting the music with the
  lid shut unmutes it.
- **Headphones:** a jack that flickers "out, in" while you plug in no longer
  pauses the music.
- **Resume:** deleting an earlier song in the queue no longer restarts the
  song from 0:00.
- **Shuffle:** "Play album" turns Shuffle off and "Shuffle album" turns it on.
  Turning Shuffle off puts the songs back in album order, and turning it on
  mid-song keeps that song first.
- **Song names:** numbers that are part of a title stay ("99 Luftballons").
- **Sorting** of file names with long numbers, and `.m3u` files saved by
  Windows editors.
- **New:** multi-disc albums (`CD1` / `CD2`, `Disc 1` / `Disc 2`) show as one
  album.

## v0.2.0 (2026-12-10)

- **Albums:** one folder per album under `Music/Albums`, each played as a
  playlist. Names come from the files and folders; tags are only a fallback.
- **Close the lid and keep listening:** the screen turns off and the music
  keeps playing. With nothing playing, the lid does what Knulli normally does.
- Knulli's battery saver no longer mutes the music after 5 minutes.
- Music plays through PipeWire, so headphones, HDMI and Bluetooth switch over
  automatically. Pulling the headphones out pauses the music.

## v0.1.0 (2026-12-10)

First release: a Music tab in KOReader's top menu on the Anbernic RG34XXSP
(Knulli + PortMaster KOReader), with L1/R1/R2/L2 for previous, next,
play/pause and the music panel anywhere in KOReader.
