package.path = "/plugin/?.lua;/stubs/?.lua;/ko/frontend/?.lua;" .. package.path
local UIManager = require("ui/uimanager")
local Mpv = require("bitewing_mpvipc")
local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local function sleep(s) os.execute("sleep " .. s) end

-- Fake RG34XXSP hardware: an "input device" we can write lid/headphone
-- events into, and Knulli commands that are recorded instead of run.
local ffi = require("ffi")
local Device = require("bitewing_device")
os.execute("rm -rf /tmp/fakeinput /tmp/bs /tmp/usersys; mkdir -p /tmp/fakeinput /tmp/bs /tmp/usersys")
local EVDEV = "/tmp/fakeinput/event0"
io.open(EVDEV, "w"):close()
Device.input_dir = "/tmp/fakeinput"
Device.accept_unknown = true
Device.pause_file = "/tmp/bs/bitewing.pause"
Device.lid_save = "/tmp/usersys/.bitewing-lid"
Device.hdmi_state_file = "/tmp/hdmi-state" -- no TV plugged in
do local h = io.open(Device.hdmi_state_file, "w"); h:write("HDMI=0\n"); h:close() end
local cmds, lid_setting = {}, "suspend"
Device.sh = function(c)
    table.insert(cmds, c)
    lid_setting = c:match("batocera%-settings%-set system%.lid (%a+)") or lid_setting
    return 0
end
Device.capture = function(c)
    if c:match("^command %-v") then return "/usr/bin/" .. c:match("(%S+)$") end
    if c:match("settings%-get system%.lid") then return lid_setting end
    return ""
end
local function ran(pattern) for _, c in ipairs(cmds) do if c:match(pattern) then return true end end return false end
local function hw_event(type_, code, value)
    local e = ffi.new("struct bitewing_input_event")
    e.type, e.code, e.value = type_, code, value
    local f = io.open(EVDEV, "ab"); f:write(ffi.string(e, ffi.sizeof(e))); f:close()
end
local function exists(path) local f = io.open(path) if f then f:close() return true end return false end
local function slurp(path) local f = io.open(path) if not f then return nil end local t = f:read("*a") f:close() return t end

print("== load plugin")
local Bitewing = dofile("/plugin/main.lua")
local registered
local plugin = Bitewing:new{ ui = { menu = { registerToMainMenu = function(_, w) registered = w end } } }
check(registered == plugin, "registers with the main menu")
check(io.open("resources/icons/mdlight/appbar.music.svg") ~= nil, "tab icon copied into KOReader icons")
check(require("dispatcher").actions.bitewing_toggle ~= nil, "dispatcher actions registered")

print("== welcome / help")
local function help_text()
    plugin:showHelp(true)
    local w = require("ui/uimanager").last()
    require("ui/uimanager"):close(w)
    return w.text or ""
end
check(help_text():match("Close the lid while music plays"), "mentions the lid where Bitewing can handle it")
Device.input_dir, Device.lid_probed = "/tmp/no-input-devices", nil
check(not help_text():match("lid"), "no lid sensor: no lid promises")
Device.input_dir, Device.lid_probed = "/tmp/fakeinput", nil

print("== menu tab (real KOReader MenuSorter + menu order files)")
local MenuSorter = require("ui/menusorter")
local function tabs(prefix, defaults)
    plugin:addToMainMenu(defaults)
    return MenuSorter:mergeAndSort(prefix, defaults, require("ui/elements/" .. prefix .. "_menu_order"))
end
local reader = tabs("reader", { ["KOMenu:menu_buttons"] = {}, navi = { icon = "appbar.navigation" }, typeset = { icon = "appbar.typeset" },
    setting = { icon = "appbar.settings" }, tools = { icon = "appbar.tools" }, search = { icon = "appbar.search" },
    filemanager = { icon = "appbar.filebrowser" }, main = { icon = "appbar.menu" } })
local fm = tabs("filemanager", { ["KOMenu:menu_buttons"] = {}, filemanager_settings = { icon = "appbar.filebrowser" },
    setting = { icon = "appbar.settings" }, tools = { icon = "appbar.tools" }, search = { icon = "appbar.search" },
    main = { icon = "appbar.menu" } })
local function find_tab(t) for i, tab in ipairs(t) do if tab.icon == "appbar.music" then return tab, i, #t end end end
local music, idx, n = find_tab(reader)
check(music ~= nil and idx == n - 1, "reader: Music tab present, just before the last tab (" .. tostring(idx) .. "/" .. tostring(n) .. ")")
local fmtab, fidx, fn = find_tab(fm)
check(fmtab ~= nil and fidx == fn - 1, "file browser: Music tab present (" .. tostring(fidx) .. "/" .. tostring(fn) .. ")")
for i, it in ipairs(music) do
    print(string.format("     %2d %-28s %s", i, it.text or (it.text_func and it.text_func()) or "?", it.separator and "-----" or ""))
end
check(#music == 14, "tab has 14 entries")
local function item(id) for _, it in ipairs(music) do if it.id == id then return it end end error("no item " .. id) end
local function now() return item("bitewing_now").text_func() end
-- Resuming jumps to the saved spot once mpv has opened the song. If that
-- takes more than half a second (a slow machine, such as a busy test
-- runner), Bitewing retries every 0.2 s from KOReader's task scheduler,
-- which these tests otherwise only run when told to. Run the retries the
-- way KOReader would, until the jump is done (at most 5 s).
local function wait_for_resume()
    for _i = 1, 25 do
        local pending = false
        for _j, task in ipairs(UIManager.tasks) do
            if task.t <= 0.2 then pending = true end
        end
        if not pending then return end
        sleep(0.2)
        UIManager.runTasks(0.2)
    end
end

print("== settings: choose music folder")
local settings_item = item("bitewing_settings")
Bitewing.Player:set("music_dir", "/tmp/not-made-yet/music")
settings_item.sub_item_table[1].callback(nil)
local chooser = UIManager.last()
check(chooser.kind == "pathchooser" and chooser.select_file == false, "folder chooser opens")
check(chooser.path == "/tmp", "a music folder that doesn't exist yet: starts at the nearest folder above it (" .. tostring(chooser.path) .. ")")
chooser.onConfirm("/music")
check(settings_item.sub_item_table[1].text_func() == "Music folder: /music", "music folder saved")

print("== playback")
check(now() == "Nothing playing", "idle status: " .. now())
item("bitewing_playall").callback()
sleep(1)
check(now() == "Playing: First Light – Album A", "play all starts first track, named from file + folder (not tags): " .. now())
item("bitewing_next").callback(); sleep(0.7)
check(now() == "Playing: Second Wind – Album A", "next: " .. now())
item("bitewing_prev").callback(); sleep(0.7)
check(now() == "Playing: First Light – Album A", "prev: " .. now())
item("bitewing_toggle").callback(); sleep(0.3)
check(now():match("^Paused: ") ~= nil, "pause: " .. now())
check(item("bitewing_toggle").text_func() == "Play (R2)", "toggle label shows Play (R2) while paused: " .. item("bitewing_toggle").text_func())
check(item("bitewing_next").text_func() == "Next song (R1)" and item("bitewing_prev").text_func() == "Previous song (L1)", "labels show shoulder buttons")
item("bitewing_toggle").callback(); sleep(0.3)
check(now():match("^Playing: ") ~= nil, "resume: " .. now())
-- Prev after >3 s restarts the current track
Mpv:command("seek", 10, "absolute"); sleep(0.3)
item("bitewing_prev").callback(); sleep(0.5)
local pos = Mpv:command("get_property", "time-pos")
check(type(pos) == "number" and pos < 3 and now():match("First Light"), "prev after 3 s restarts track (pos " .. tostring(pos) .. ")")

print("== volume")
item("bitewing_volume").callback()
local spin = UIManager.last()
check(spin.kind == "spinwidget" and spin.value == 70, "volume dialog opens at 70")
spin.value = 40; spin.callback(spin)
check(Mpv:command("get_property", "volume") == 40, "mpv volume set to 40")
plugin:onBitewingVolUp()
check(Mpv:command("get_property", "volume") == 45, "volume-up shortcut -> 45")

print("== now playing dialog")
plugin:showNowPlaying()
local d = UIManager.last()
print("     " .. d.title:gsub("\n", "\n     "))
check(d.kind == "buttondialog" and d.title:match("^First Light\nAlbum A\n") and d.title:match("track 1 of 6"), "dialog shows song, album, position")
check(not d.title:match("Tag"), "tags not used when the names are fine")
check(d.title:match("L1 previous   ·   R1 next\nL2 music panel   ·   R2 play/pause"), "dialog shows button hints on two lines")
check(d.selected.x == 2 and d.selected.y == 1, "focus starts on Play/Pause")
d.buttons[1][3].callback()   -- Next
sleep(0.5); UIManager.runTasks(0.5)
local d2 = UIManager.last()
check(d.closed and d2 ~= d and d2.title:match("Second Wind"), "Next button advances and dialog refreshes")
check(d2.buttons[4][2].text == "Albums", "panel links to Albums")
d2.buttons[4][3].callback()
check(d2.closed, "Close button closes the dialog")
UIManager.runTasks()
UIManager.tasks = {}

print("== albums (Music/Albums/<album>, each album is a playlist)")
local Library = require("bitewing_library")
check(Library.albumsRoot("/music") == "/music/Albums", "finds the Albums folder")
plugin:showAlbums()
local al = UIManager.last()
for i, it in ipairs(al.item_table) do print("     " .. i .. " " .. it.text .. "  [" .. tostring(it.mandatory) .. "]") end
check(al.title == "Albums (3)", "album list title: " .. tostring(al.title))
check(al.line_color == "white" and al.linesize == 5, "lists have no line under every row, and a thick focus line, so the D-pad's focus stands out")
check(al.focused_entry == al.item_table[1], "the focus shows on the first album as soon as the list opens")
check(al.item_table[1].text == "Album A" and al.item_table[1].mandatory == "2 songs"
    and al.item_table[2].text == "Album B" and al.item_table[3].text == "Artist X / Album C"
    and al.item_table[3].mandatory == "1 song", "one entry per album folder, with song counts")
al.item_table[1].callback()
for i, it in ipairs(al.item_table) do print("     A" .. i .. " " .. it.text) end
check(al.focused_entry == al.item_table[1], "an opened album shows the focus on its first row")
check(al.shown_title == "Album A" and al.item_table[1].text == "Play album" and al.item_table[2].text == "Shuffle album"
    and al.item_table[3].text == "1. First Light" and al.item_table[4].text == "2. Second Wind", "album shows its songs in folder order")
al.item_table[1].callback(); sleep(1)
check(al.closed and now() == "Playing: First Light – Album A" and Mpv:command("get_property", "playlist-count") == 2,
    "Play album queues just that album: " .. now())
plugin:showAlbums()
al = UIManager.last()
al.item_table[3].callback()
al.item_table[3].callback(); sleep(1)
check(now() == "Playing: Gamma – Album C", "file named 'Track 01' falls back to its title tag; album still from folder: " .. now())
check(Library.songName("/x/1-03 Song.flac") == "Song" and Library.songName("/x/07. Song.mp3") == "Song"
    and Library.songName("/x/01 Song.mp3") == "Song" and Library.songName("/x/3 - Song.mp3") == "Song", "track numbers stripped from names")
os.execute("rm -rf /tmp/names; mkdir -p /tmp/names/Mixed /tmp/names/Num"
    .. " && touch '/tmp/names/Mixed/99 Luftballons.mp3' '/tmp/names/Mixed/7 Rings.mp3' '/tmp/names/Mixed/Hello.mp3'"
    .. " && touch '/tmp/names/Num/1 Intro.mp3' '/tmp/names/Num/2 Song.mp3' '/tmp/names/Num/10 Outro.mp3'")
Library.clearCache()
check(Library.songName("/tmp/names/Mixed/99 Luftballons.mp3") == "99 Luftballons" and Library.songName("/tmp/names/Mixed/7 Rings.mp3") == "7 Rings",
    "numbers that are part of a title stay: " .. Library.songName("/tmp/names/Mixed/99 Luftballons.mp3"))
check(Library.songName("/tmp/names/Num/1 Intro.mp3") == "Intro" and Library.songName("/tmp/names/Num/10 Outro.mp3") == "Outro",
    "in a folder numbered '1 Intro', '2 Song', the numbers are track numbers")
check(Library.isGenericName("/x/Track 05.mp3") and Library.isGenericName("/x/12.mp3") and not Library.isGenericName("/x/01 Real Name.mp3"), "generic file names detected")
local sorted = { "Track 10.mp3", "Track 2.mp3", "20240101123456789012345 b.mp3", "20240101123456789012344 a.mp3", "track 02b.mp3" }
table.sort(sorted, Library.naturalLess)
check(table.concat(sorted, "|") == "20240101123456789012344 a.mp3|20240101123456789012345 b.mp3|Track 2.mp3|track 02b.mp3|Track 10.mp3",
    "natural sort, including very long numbers: " .. table.concat(sorted, "|"))
local huge = { "id 9" .. string.rep("0", 20), "id 1" .. string.rep("0", 21), "id 00042" }
table.sort(huge, Library.naturalLess)
check(huge[1] == "id 00042" and huge[2]:match("^id 9") and huge[3]:match("^id 1"),
    "numbers longer than 20 digits sort by size: " .. table.concat(huge, "|"))
local bom = io.open("/music/bom.m3u", "w"); bom:write("\239\187\191Singles/beta.mp3\r\nAlbums/Album B/untagged song 2.ogg\r\n"); bom:close()
local bl = Library.readPlaylist("/music/bom.m3u")
os.remove("/music/bom.m3u")
check(#bl == 2 and bl[1] == "/music/Singles/beta.mp3", "playlist saved with a BOM and Windows line endings keeps its first song")
check(Library.albumName("/music/Albums/loose.mp3", "/music") == nil and Library.albumName("/music/Albums/A/x.mp3", "/music") == "A", "album from folder, none for loose songs")

os.execute("rm -rf /tmp/discs; mkdir -p '/tmp/discs/Albums/Big Album/CD1' '/tmp/discs/Albums/Big Album/CD2' '/tmp/discs/Albums/Big Album/Scans'"
    .. " && cp '/music/Albums/Album A/01 First Light.mp3' '/tmp/discs/Albums/Big Album/CD1/01 Opening.mp3'"
    .. " && cp '/music/Albums/Album A/01 First Light.mp3' '/tmp/discs/Albums/Big Album/CD1/02 Middle.mp3'"
    .. " && cp '/music/Albums/Album A/01 First Light.mp3' '/tmp/discs/Albums/Big Album/CD2/01 Encore.mp3'")
local da = Library.albums("/tmp/discs/Albums")
check(#da == 1 and da[1].name == "Big Album" and da[1].count == 3, "an album split into CD1/CD2 folders is one album with all its songs")
check(Library.albumName("/tmp/discs/Albums/Big Album/CD2/01 Encore.mp3", "/tmp/discs") == "Big Album", "a song in CD2 belongs to the album")
plugin:showBrowser("/tmp/discs/Albums/Big Album")
local dm = UIManager.last()
for i, it in ipairs(dm.item_table) do print("     D" .. i .. " " .. it.text) end
check(dm.item_table[1].text == "Play album" and #dm.item_table == 5 and dm.item_table[5].text == "3. Encore",
    "the album lists every disc's songs in order (no CD/Scans folders)")
UIManager:close(dm)

-- Music folder pointed straight at one album.
Bitewing.Player:set("music_dir", "/music/Albums/Album A")
plugin:showAlbums()
local one = UIManager.last()
check(one.title == "Albums (1)" and one.item_table[1].text == "Album A" and one.item_table[1].mandatory == "2 songs",
    "a music folder that is itself an album shows as that album: " .. tostring(one.title))
UIManager:close(one)
Bitewing.Player:set("music_dir", "/music")

-- Back from an album: the album list again, with that album focused.
plugin:showAlbums()
al = UIManager.last()
al.item_table[3].callback()
check(al.shown_title == "Artist X / Album C", "opens the third album: " .. tostring(al.shown_title))
al:onClose()
check(al.shown_title == "Albums (3)" and al.item_table[3].text == "Artist X / Album C" and al.focused_entry == al.item_table[3],
    "Back from an album: the album list, with that album focused (not the first)")
al:onClose()
check(al.closed, "Back again closes the list")
local MenuClass = require("ui/widget/menu")
MenuClass.perpage = 2
plugin:showAlbums()
al = UIManager.last()
al.item_table[3].callback()
al:onClose()
check(al.page == 2 and al.focused_entry == al.item_table[3], "... on the page that album is on (page " .. tostring(al.page) .. ")")
MenuClass.perpage = 10
UIManager:close(al)

print("== browser")
plugin:showBrowser("/music")
local m = UIManager.last()
for i, it in ipairs(m.item_table) do print("     " .. i .. " " .. it.text) end
check(m.item_table[1].text == "Play all" and m.item_table[3].text == "Albums/" and m.item_table[3].mandatory == "3" and m.item_table[4].text == "Singles/", "lists folders like the file browser (with counts)")
check(m.title == "Music", "browser title")
check(m.focused_entry == m.item_table[1], "the focus shows on the first row as soon as the folder list opens")
os.execute("mkdir -p /music/Empty/Sub")
plugin:showBrowser("/music/Empty")
local e = UIManager.last()
check(e.item_table[1].text == "Play all", "a folder with subfolders offers Play all")
e.item_table[1].callback()
local msg = UIManager.last()
check(not e.closed and msg.text and msg.text:match("No songs in:\n/music/Empty"), "Play all with no songs under it says so and stays open")
os.execute("rm -rf /music/Empty")
UIManager:close(msg); UIManager:close(e)
local pl
for _, it in ipairs(m.item_table) do if it.mandatory == "playlist" then pl = it end end
check(pl ~= nil, "lists playlists")
m.item_table[3].callback()   -- open Albums
m.item_table[4].callback()   -- open Album B
for i, it in ipairs(m.item_table) do print("     B" .. i .. " " .. it.text) end
check(m.shown_title == "Music/Albums/Album B" and #m.item_table_stack == 2 and m.item_table[1].text == "Play album", "enters subfolders: " .. tostring(m.shown_title))
m:onClose()
check(m.shown_title == "Music/Albums" and m.focused_entry and m.focused_entry.text == "Album B/",
    "Back: the folder above, with its own title, and the folder you were in focused: " .. tostring(m.shown_title))
m:onClose()
check(m.shown_title == "Music" and m.focused_entry and m.focused_entry.text == "Albums/",
    "Back again: the top folder, with Albums/ focused: " .. tostring(m.shown_title))
m.item_table[3].callback()   -- Albums
m.item_table[4].callback()   -- Album B
m.item_table[4].callback()   -- second track of Album B
sleep(1)
check(m.closed and now() == "Playing: untagged song 10 – Album B", "tapping a track plays it: " .. now())
check(Mpv:command("get_property", "playlist-count") == 2, "queue = that folder")
pl.callback(); sleep(1)
check(now() == "Playing: beta – Singles", "playlist plays: " .. now())

print("== queue")
plugin:showQueue()
local q = UIManager.last()
for i, it in ipairs(q.item_table) do print("     " .. it.text) end
check(q.item_table[2].text == "2. First Light" and q.item_table[1].text == "1. beta" and q.item_table[1].bold and q.item_table[1].mandatory == "now playing", "current song is bold + marked")
q.item_table[2].callback(); sleep(0.7)
check(q.closed and now():match("First Light"), "selecting from queue jumps: " .. now())
plugin:showQueue()
q = UIManager.last()
check(q.focused_entry == q.item_table[2] and q.item_table[2].mandatory == "now playing", "Up next opens with the song playing focused")
UIManager:close(q)

print("== shuffle / repeat")
item("bitewing_playall").callback(); sleep(0.5)
item("bitewing_shuffle").callback()
check(item("bitewing_shuffle").checked_func() == true, "shuffle on")
check(now():match("^Playing"), "playback continues after shuffling")
item("bitewing_shuffle").callback()
check(item("bitewing_shuffle").checked_func() == false, "shuffle off")
local rep = item("bitewing_repeat")
check(rep.text_func() == "Repeat: All songs", "repeat default all")
check(Mpv:command("get_property", "loop-playlist") == "inf", "mpv loop-playlist = inf")
rep.sub_item_table[2].callback()
check(rep.text_func() == "Repeat: Current song" and rep.sub_item_table[2].checked_func() and Mpv:command("get_property", "loop-file") == "inf", "repeat current song -> loop-file")
rep.sub_item_table[3].callback()
check(Mpv:command("get_property", "loop-file") == false and Mpv:command("get_property", "loop-playlist") == false, "repeat off")
rep.sub_item_table[1].callback()
item("bitewing_shuffleall").callback(); sleep(0.5)
check(now():match("^Playing"), "shuffle all plays: " .. now())
check(item("bitewing_shuffle").checked_func() == true, "Shuffle all turns the Shuffle setting on")
local function queue_files()
    local out = {}
    for i, e in ipairs(Mpv:command("get_property", "playlist")) do out[i] = e.filename end
    return out
end
local natural = Library.scan("/music")
local playing_before = Mpv:command("get_property", "path")
check(Mpv:command("get_property", "playlist-pos") == 0, "shuffled queue starts at the top")
item("bitewing_shuffle").callback() -- off
sleep(0.3)
check(table.concat(queue_files(), "|") == table.concat(natural, "|"), "turning Shuffle off puts the songs back in order")
check(Mpv:command("get_property", "path") == playing_before, "and the current song keeps playing")
item("bitewing_shuffle").callback() -- on again, mid-song
sleep(0.3)
check(Mpv:command("get_property", "playlist-pos") == 0 and Mpv:command("get_property", "path") == playing_before,
    "turning Shuffle on keeps the song and puts it first, so every other song comes up next")
item("bitewing_playall").callback(); sleep(0.5)
check(item("bitewing_shuffle").checked_func() == false and table.concat(queue_files(), "|") == table.concat(natural, "|"),
    "Play all turns Shuffle off and plays in order")
-- Resuming a shuffled queue keeps it shuffled, and Shuffle can still be
-- turned off afterwards.
item("bitewing_shuffleall").callback(); sleep(0.5)
local shuffled = table.concat(queue_files(), "|")
local shuffled_song = Mpv:command("get_property", "path")
item("bitewing_stop").callback(); sleep(0.5)
check(Bitewing.Player.queue_settings:readSetting("order") ~= nil, "a shuffled queue saves its album order too")
item("bitewing_toggle").callback(); sleep(0.7)
check(table.concat(queue_files(), "|") == shuffled and Mpv:command("get_property", "path") == shuffled_song
    and item("bitewing_shuffle").checked_func() == true, "resume: same shuffled queue, same song")
item("bitewing_shuffle").callback() -- off
sleep(0.3)
check(table.concat(queue_files(), "|") == table.concat(natural, "|") and Mpv:command("get_property", "path") == shuffled_song,
    "turning Shuffle off after resuming puts the songs back in order")
Bitewing.Player:saveState()
check(Bitewing.Player.queue_settings:readSetting("order") == nil, "not shuffled: no album order saved")
UIManager.runTasks(); UIManager.tasks = {}
-- Shuffle changed while stopped: resume follows it, same song, same spot.
item("bitewing_playall").callback(); sleep(0.3)
item("bitewing_next").callback(); sleep(0.3)
Mpv:command("seek", 12, "absolute"); sleep(0.3)
local song = Mpv:command("get_property", "path")
item("bitewing_stop").callback()
item("bitewing_shuffle").callback() -- on, while stopped
item("bitewing_toggle").callback(); wait_for_resume(); sleep(0.5)
local tpos = Mpv:command("get_property", "time-pos")
check(Mpv:command("get_property", "path") == song and Mpv:command("get_property", "playlist-pos") == 0
    and type(tpos) == "number" and tpos >= 11 and tpos < 16,
    "Shuffle turned on while stopped: resume shuffles, same song first, same spot (" .. tostring(tpos) .. ")")
item("bitewing_shuffle").callback() -- off
sleep(0.3)
check(table.concat(queue_files(), "|") == table.concat(natural, "|") and Mpv:command("get_property", "path") == song,
    "and turning it off again puts the songs in order")
item("bitewing_shuffle").callback() -- on: the queue is shuffled now
sleep(0.3)
song = Mpv:command("get_property", "path")
Mpv:command("seek", 12, "absolute"); sleep(0.3)
item("bitewing_stop").callback()
item("bitewing_shuffle").callback() -- off, while stopped
item("bitewing_toggle").callback(); wait_for_resume(); sleep(0.5)
tpos = Mpv:command("get_property", "time-pos")
check(table.concat(queue_files(), "|") == table.concat(natural, "|") and Mpv:command("get_property", "path") == song
    and type(tpos) == "number" and tpos >= 11 and tpos < 16,
    "Shuffle turned off while stopped: resume plays in order, same song, same spot (" .. tostring(tpos) .. ")")
UIManager.runTasks(); UIManager.tasks = {}
item("bitewing_playall").callback(); sleep(0.5)

print("== stop + resume where you left off")
item("bitewing_playall").callback(); sleep(0.5)
item("bitewing_next").callback(); sleep(0.5)
Mpv:command("seek", 12, "absolute"); sleep(0.5)
item("bitewing_stop").callback(); sleep(0.5)
check(not Mpv:isRunning(), "stop quits mpv")
check(now() == "Nothing playing", "status after stop")
check(item("bitewing_stop").enabled_func() == false, "stop greyed out when not playing")
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1.5)
local t = Mpv:command("get_property", "time-pos")
check(now():match("Second Wind") and type(t) == "number" and t >= 11 and t < 16, "play resumes same track at ~12 s (" .. tostring(t) .. ")")
UIManager.runTasks()
item("bitewing_next").callback(); sleep(0.7)
t = Mpv:command("get_property", "time-pos")
check(type(t) == "number" and t < 3, "next track after resume starts at 0 (" .. tostring(t) .. ")")
-- A song earlier in the saved queue was deleted: still resume the right
-- song at the right spot.
item("bitewing_prev").callback(); sleep(0.5)
Mpv:command("seek", 12, "absolute"); sleep(0.5)
item("bitewing_stop").callback(); sleep(0.5)
local settings = Bitewing.Player.settings
local queue_settings = Bitewing.Player.queue_settings
local saved_queue = queue_settings:readSetting("queue")
check(settings:readSetting("last_queue") == nil and #saved_queue == 6, "the queue is saved in its own file")
local missing = { "/music/gone.mp3" }
for _, p in ipairs(saved_queue) do table.insert(missing, p) end
queue_settings:saveSetting("queue", missing)
settings:saveSetting("last_index", settings:readSetting("last_index") + 1)
settings:flush()
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1.5)
t = Mpv:command("get_property", "time-pos")
check(now():match("Second Wind") and type(t) == "number" and t >= 11 and t < 16, "resume skips a deleted song and keeps the spot (" .. tostring(t) .. ")")
UIManager.runTasks()
-- Skipping right after resuming: the next song starts at 0:00, not at the
-- resumed spot.
item("bitewing_stop").callback(); sleep(0.5)
item("bitewing_toggle").callback()
item("bitewing_next").callback(); sleep(0.7)
t = Mpv:command("get_property", "time-pos")
check(type(t) == "number" and t < 3, "next straight after resume starts at 0:00 (" .. tostring(t) .. ")")
UIManager.runTasks(); UIManager.tasks = {}
-- Stopped in the last seconds of a song: resume plays the next song from
-- the start instead of skipping through the queue.
item("bitewing_stop").callback(); sleep(0.5)
local idx_before = settings:readSetting("last_index")
settings:saveSetting("last_time", 39.5); settings:flush()
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1.5)
t = Mpv:command("get_property", "time-pos")
local pos_now = Mpv:command("get_property", "playlist-pos")
check(pos_now == idx_before and type(t) == "number" and t < 3,
    "resuming at a song's very end goes on to the next song from 0:00 (song " .. tostring(pos_now) .. ", " .. tostring(t) .. ")")
UIManager.runTasks(); UIManager.tasks = {}

-- Play pressed straight after Stop starts a fresh player.
item("bitewing_stop").callback()
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1)
check(now():match("^Playing"), "Play straight after Stop plays: " .. now())
UIManager.runTasks(); UIManager.tasks = {}
-- Autosave only writes what changed.
item("bitewing_toggle").callback(); sleep(0.3) -- pause
local P0 = Bitewing.Player
P0:saveState()
local flushes, qflushes = settings.flushed or 0, queue_settings.flushed or 0
P0:saveState(); P0:saveState()
check((settings.flushed or 0) == flushes and (queue_settings.flushed or 0) == qflushes, "paused: autosave writes nothing")
Mpv:command("seek", 5, "relative"); sleep(0.3)
P0:saveState()
check((settings.flushed or 0) == flushes + 1 and (queue_settings.flushed or 0) == qflushes, "new spot: only the small settings file is written")
-- Settings saved by Bitewing 0.3 (queue inside bitewing.lua) still resume.
item("bitewing_stop").callback(); sleep(0.5)
local old_queue = queue_settings:readSetting("queue")
queue_settings:delSetting("queue")
settings:saveSetting("last_queue", old_queue); settings:saveSetting("last_index", 2); settings:saveSetting("last_time", 12)
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1)
t = Mpv:command("get_property", "time-pos")
check(now():match("Second Wind") and type(t) == "number" and t >= 11 and t < 16, "resumes from settings saved by Bitewing 0.3 (" .. tostring(t) .. ")")
P0:saveState()
check(settings:readSetting("last_queue") == nil and #queue_settings:readSetting("queue") == 6, "and moves the queue to its own file")
UIManager.runTasks(); UIManager.tasks = {}
-- An mpv that is slow to set itself up (a slow device loading mpv's Lua
-- scripts) already answers Bitewing, then goes back to song 1 once it's
-- ready. Resume must still play the saved song, at the saved spot.
item("bitewing_stop").callback(); sleep(0.5)
os.execute("mkdir -p /tmp/slowmpv")
local slow = io.open("/tmp/slowmpv/slowstart.lua", "w")
slow:write("local t0 = mp.get_time()\nwhile mp.get_time() - t0 < 1.5 do end\n"); slow:close()
slow = io.open("/tmp/slowmpv/mpv", "w")
slow:write('#!/bin/sh\nexec /usr/local/bin/mpv "$@" --script=/tmp/slowmpv/slowstart.lua\n'); slow:close()
os.execute("chmod +x /tmp/slowmpv/mpv")
pcall(ffi.cdef, "int setenv(const char *, const char *, int);")
local normal_path = os.getenv("PATH")
ffi.C.setenv("PATH", "/tmp/slowmpv:" .. normal_path, 1)
settings:saveSetting("last_index", 2); settings:saveSetting("last_time", 12); settings:flush()
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1)
t = Mpv:command("get_property", "time-pos")
check(now():match("Second Wind") and type(t) == "number" and t >= 11 and t < 16,
    "an mpv slow to start (loading its scripts) still resumes the saved song and spot (" .. tostring(t) .. ")")
ffi.C.setenv("PATH", normal_path, 1)
UIManager.runTasks(); UIManager.tasks = {}

print("== RG34XXSP shoulder buttons (gptokeyb sends F8..F11)")
local Event = require("ui/event")
local Key = require("device/key")
UIManager.tasks = {}
local got = {}
local reader = { kind = "reader", onKeyPress = function(_, key) table.insert(got, key.key); return true end }
require("apps/reader/readerui").instance = reader
UIManager:show(reader)
local function press(name) return UIManager:sendEvent(Event:new("KeyPress", Key:new(name, {}))) end
item("bitewing_playall").callback(); sleep(0.7)
press("F9"); sleep(0.7)
check(now():match("Second Wind") and #got == 0, "R1 = next song, and KOReader doesn't also see the key: " .. now())
press("F8"); sleep(0.7)
check(now():match("First Light"), "L1 = previous song: " .. now())
press("F11"); sleep(0.3)
check(now():match("^Paused"), "R2 = pause: " .. now())
press("F11"); sleep(0.3)
check(now():match("^Playing"), "R2 = play again")
UIManager.runTasks()
local toast = UIManager.last()
check(toast.kind == "notification" and toast.toast and toast.text:match("First Light"), "toast shows the song: " .. tostring(toast.text))
local n = 0; for _, e in ipairs(UIManager._window_stack) do if e.widget.toast then n = n + 1 end end
check(n == 1, "rapid presses show one toast, not a pile (" .. n .. ")")
UIManager:close(toast)
UIManager:sendEvent(Event:new("KeyRepeat", Key:new("F9", {}))); sleep(0.5)
check(now():match("First Light"), "holding R1 does not skip songs")
press("F10")
local panel = UIManager.last()
check(panel.kind == "buttondialog", "L2 opens the music panel")
check(panel:highlighted() == "Pause", "the panel opens with only Play/Pause highlighted: " .. panel:highlighted())
panel:moveFocusTo(2, 2) -- d-pad: down to Volume +
check(panel:highlighted() == "Volume +", "moving highlights only the new button: " .. panel:highlighted())
sleep(1.1); UIManager.runTasks(1) -- the panel redraws itself (the time moved on)
local redrawn = UIManager.last()
check(redrawn ~= panel and redrawn.kind == "buttondialog" and redrawn:highlighted() == "Volume +",
    "after the panel redraws, the highlight stays on Volume + alone: " .. redrawn:highlighted())
panel = redrawn
press("F9"); sleep(0.5); UIManager.runTasks(0.5)
local panel2 = UIManager.last()
check(now():match("Second Wind") and panel2.kind == "buttondialog" and panel2.title:match("Second Wind"), "R1 inside the panel skips and the panel updates")
press("F10")
check(UIManager.last() == reader, "L2 again closes the panel")
-- Works on top of other KOReader screens too (e.g. a list or a dialog).
local list = { kind = "list", layout = { { "a" }, { "b" } }, selected = { x = 1, y = 1 }, onKeyPress = reader.onKeyPress }
UIManager:show(list)
press("F8"); sleep(0.7)
check(now():match("First Light") and #got == 0, "shoulders control music over other screens too")

print("== d-pad left/right keeps KOReader navigation")
got = {}
press("LPgFwd")
check(got[1] == "LPgFwd", "in a list: d-pad right still flips the page")
local dlg = { kind = "dialog", layout = { { "ok", "cancel" } }, selected = { x = 1, y = 1 }, onKeyPress = reader.onKeyPress }
UIManager:show({ kind = "container", [1] = dlg, onKeyPress = function(_, key) return dlg:onKeyPress(key) end })
press("LPgFwd"); press("LPgBack")
check(got[2] == "Right" and got[3] == "Left", "in a dialog row: d-pad left/right move sideways (" .. tostring(got[2]) .. "," .. tostring(got[3]) .. ")")
UIManager:close(UIManager.last()); UIManager:close(list)
got = {}
reader.layout = { { "x", "y" } }; reader.selected = { x = 1, y = 1 }
press("LPgFwd")
check(got[1] == "LPgFwd", "in a book: d-pad still turns pages")
press("Up")
check(got[2] == "Up", "other keys untouched")

print("== remap shoulder buttons")
local sb = item("bitewing_settings").sub_item_table[3].sub_item_table
check(sb[1].text_func() == "L1: Previous song" and sb[4].text_func() == "R2: Play / pause", "settings list current mapping")
sb[1].sub_item_table[5].callback()  -- L1 -> Volume up
check(sb[1].text_func() == "L1: Volume up", "L1 remapped")
local v0 = Mpv:command("get_property", "volume")
press("F8")
check(Mpv:command("get_property", "volume") == v0 + 5, "L1 now raises volume")
local Pv = Bitewing.Player
Pv:setVolume(145); press("F8")
check(Mpv:command("get_property", "volume") == 150 and Pv:volume() == 150, "volume goes up to 150% (louder than 100%)")
press("F8")
check(Mpv:command("get_property", "volume") == 150 and Pv:volume() == 150, "and stops at 150%")
Pv:setVolume(v0)
-- The system's own volume for Bitewing's stream (PipeWire keeps one per app).
local real_get, real_cmd = Mpv.getProperties, Mpv.command
local sent
local function stream_at(ao, vol)
    sent = nil
    Mpv.getProperties = function() return { ["current-ao"] = ao, ["ao-volume"] = vol } end
    Mpv.command = function(_, ...) sent = { ... }; return true end
    Pv.watch.stream_checked = false
    Pv:checkStreamVolume()
    Mpv.getProperties, Mpv.command = real_get, real_cmd
end
stream_at("pipewire", 40)
check(sent and sent[1] == "set_property" and sent[2] == "ao-volume" and sent[3] == 100 and Pv.watch.stream_checked,
    "PipeWire gave Bitewing's sound 40%: set back to 100%")
stream_at("pulse", 100)
check(sent == nil and Pv.watch.stream_checked, "already at 100%: left alone")
stream_at("alsa", 40)
check(sent == nil, "through ALSA (where it's the system volume): left alone")
stream_at(nil, nil)
check(sent == nil and not Pv.watch.stream_checked, "no sound output yet: checks again later")
check(item("bitewing_prev").text_func() == "Previous song", "menu label drops the hint when no button does it")
sb[5].callback(nil)
check(sb[1].text_func() == "L1: Previous song", "reset to defaults")
UIManager:close(reader)

print("== lid: close while playing = screen off, music keeps going")
local P = Bitewing.Player
local EV_KEY, EV_SW, KEY_INSERT, KEY_DELETE, SW_HP = 1, 5, 110, 111, 2
local function tick(n) for _ = 1, n or 1 do P:watchTick() end end
check(lid_setting == "none", "Knulli's lid action switched off while the player runs")
check((slurp(Device.lid_save) or ""):match("^suspend %d+") ~= nil, "the user's lid setting is remembered: " .. tostring(slurp(Device.lid_save)))
item("bitewing_playall").callback(); sleep(0.7)
cmds = {}
hw_event(EV_KEY, KEY_INSERT, 1); hw_event(EV_KEY, KEY_INSERT, 0)
tick(4); sleep(1)
check(ran("batocera%-brightness dispoff") and not ran("pm%-suspend"), "lid closed: screen off, no suspend")
check(Mpv:command("get_property", "pause") == false and now():match("^Playing"), "music still playing with the lid closed")
check(exists(Device.pause_file), "Knulli's battery saver is told to wait (no mute after 5 min)")
local PluginShare = require("pluginshare")
check(PluginShare.pause_auto_suspend == true, "KOReader's autosuspend is told to wait (no \"Press F2\" screensaver after 15 min)")
press("F9"); sleep(0.7)
check(now():match("Second Wind"), "shoulder buttons work with the lid closed: " .. now())
-- L2 with the lid closed: once does nothing, twice quickly locks the other
-- shoulder buttons, twice again unlocks them.
local windows = #UIManager._window_stack
local beeps = {}
local real_playSound = P.playSound
P.playSound = function(self, name) table.insert(beeps, name); return real_playSound(self, name) end
press("F10"); sleep(0.8)
check(#UIManager._window_stack == windows and not P.watch.locked, "lid closed: L2 once does nothing (no panel)")
press("F10"); sleep(0.8)
check(not P.watch.locked, "two slow L2 presses don't lock")
press("F10"); press("F10")
check(P.watch.locked, "L2 twice quickly locks the shoulder buttons")
check(table.concat(beeps, ",") == "lock", "and beeps to say so (screen is off): " .. table.concat(beeps, ","))
local song = now()
press("F9"); press("F8"); press("F11"); sleep(0.5)
check(now() == song, "locked: L1, R1 and R2 do nothing: " .. now())
press("F10"); press("F10")
check(not P.watch.locked, "L2 twice again unlocks them")
check(table.concat(beeps, ",") == "lock,unlock", "with a different beep: " .. table.concat(beeps, ","))
local wav = slurp("/tmp/bitewing-lock.wav") or ""
check(wav:sub(1, 4) == "RIFF" and wav:sub(9, 12) == "WAVE" and #wav > 8000, "the beep is a WAV file (" .. #wav .. " bytes)")
local probe = io.popen("ffprobe -v error -show_entries format=duration -of csv=p=0 /tmp/bitewing-unlock.wav"):read("*a")
check(tonumber(probe) and tonumber(probe) > 0.2 and tonumber(probe) < 0.3, "about a quarter of a second long (" .. tostring(probe):gsub("%s", "") .. " s)")
local rc = os.execute("sh /plugin/mpv-launch.sh --sound /tmp/bitewing-lock.wav 70 >/dev/null 2>&1")
check(rc == 0 or rc == true, -- (LuaJIT gives 0 or true, depending on how it was built)
    "the launcher plays it through mpv and exits")
P.playSound = real_playSound
press("F9"); sleep(0.7)
check(now() ~= song and now():match("^Playing"), "unlocked: R1 skips again: " .. now())
press("F10"); press("F10")
check(P.watch.locked, "locked again before opening the lid")
tick(200)
check(not ran("pm%-suspend"), "stays awake for as long as music plays")
hw_event(EV_KEY, KEY_DELETE, 1)
tick(1)
check(ran("batocera%-brightness dispon"), "lid opened: screen back on")
check(not P.watch.locked, "opening the lid unlocks the shoulder buttons")

print("== lid: paused with the lid closed = Knulli's normal action")
cmds = {}
hw_event(EV_KEY, KEY_INSERT, 1); tick(1)
press("F11"); sleep(0.3)
check(now():match("^Paused"), "paused with the lid closed")
tick(100)
check(not ran("pm%-suspend"), "waits a minute before suspending")
tick(24)
check(ran("pm%-suspend") and not exists(Device.pause_file), "then suspends like Knulli would (battery saver released)")
check(not PluginShare.pause_auto_suspend, "and KOReader's autosuspend is released")
check(ran("pm%-suspend; batocera%-brightness dispon"), "screen comes back after waking even if the lid-open event is missed")
hw_event(EV_KEY, KEY_DELETE, 1); tick(1)
cmds = {}
hw_event(EV_KEY, KEY_INSERT, 1); tick(1)
check(ran("pm%-suspend") and not ran("dispoff"), "closing the lid with nothing playing suspends right away")
hw_event(EV_KEY, KEY_DELETE, 1); tick(1)
check(ran("dispon"), "screen on after waking")
press("F11"); sleep(0.3)

local f
print("== lid: docked to a TV (HDMI plugged in)")
f = io.open("/tmp/hdmi-state", "w"); f:write("HDMI=1\n"); f:close()
cmds = {}
press("F11"); sleep(0.3)
check(now():match("^Paused"), "paused")
hw_event(EV_KEY, KEY_INSERT, 1); tick(130)
check(ran("batocera%-brightness dispoff") and not ran("pm%-suspend") and not ran("mute"),
    "lid closed while docked: only the built-in screen goes off, never suspends (like Knulli)")
hw_event(EV_KEY, KEY_DELETE, 1); tick(1)
check(ran("dispon"), "lid opened: screen back on")
f = io.open("/tmp/hdmi-state", "w"); f:write("HDMI=0\n"); f:close()
press("F11"); sleep(0.3)

print("== lid: Knulli set to 'screen off' (mutes the system)")
local saved_lid = slurp(Device.lid_save)
f = io.open(Device.lid_save, "w"); f:write("dispoff 1\n"); f:close()
cmds = {}
press("F11"); sleep(0.3)
hw_event(EV_KEY, KEY_INSERT, 1); tick(1)
check(ran("setSystemVolume mute") and ran("dispoff"), "lid closed with music paused: screen off + muted, as Knulli would")
check(exists(Device.mute_flag), "remembers it muted (for the crash cleanup)")
press("F11"); sleep(0.3); tick(4)
check(ran("setSystemVolume unmute") and now():match("^Playing") and not exists(Device.mute_flag), "playing again with the lid shut unmutes")
hw_event(EV_KEY, KEY_DELETE, 1); tick(1)
f = io.open(Device.lid_save, "w"); f:write(saved_lid); f:close()

print("== headphones")
check(now():match("^Playing"), "playing again")
hw_event(EV_SW, SW_HP, 1); tick(1)
check(now():match("^Playing"), "plugging headphones in changes nothing")
hw_event(EV_SW, SW_HP, 0); tick(1); sleep(0.3)
local hp_toast = UIManager.last()
check(now():match("^Paused"), "unplugging headphones pauses the music: " .. now())
check(hp_toast.toast and hp_toast.text:match("Headphones unplugged"), "and says why")
UIManager:close(hp_toast)
tick(6) -- 3 seconds later
hw_event(EV_SW, SW_HP, 1); tick(1); sleep(0.3)
check(now():match("^Paused"), "plugging back in later doesn't start the music by itself")
press("F11"); sleep(0.3)
hw_event(EV_SW, SW_HP, 0); hw_event(EV_SW, SW_HP, 1); tick(1); sleep(0.3)
check(now():match("^Playing"), "a jack flickering out/in while plugging in doesn't pause: " .. now())
local launch = slurp("/plugin/mpv-launch.sh")
check(launch:match("%-%-ao=pipewire,pulse,alsa,") and launch:match("PULSE_SERVER"), "mpv plays through Knulli's PipeWire (follows the jack, HDMI, Bluetooth)")

print("== lid setting off")
local st = item("bitewing_settings").sub_item_table
local lid_item, hp_item
for _, it in ipairs(st) do
    if it.text == "Keep playing when the lid is closed" then lid_item = it end
    if it.text == "Pause when headphones are unplugged" then hp_item = it end
end
check(lid_item and lid_item.checked_func() and hp_item and hp_item.checked_func(), "lid + headphone settings, on by default")
lid_item.callback()
check(lid_setting == "suspend" and not exists(Device.lid_save), "turning it off gives the lid back to Knulli")
lid_item.callback()
check(lid_setting == "none", "turning it on takes it again")
press("F11"); sleep(0.3)
item("bitewing_stop").callback(); sleep(0.5)
check(lid_setting == "suspend" and not exists(Device.lid_save) and not exists(Device.pause_file), "stopping the music restores Knulli's lid + battery saver")
io.open(EVDEV, "w"):close()

print("== KOReader exit")
item("bitewing_toggle").callback(); wait_for_resume(); sleep(1)
check(lid_setting == "none", "playing again takes the lid")
plugin:onExit(); sleep(0.5)
check(not Mpv:isRunning(), "mpv stops when KOReader exits")
check(lid_setting == "suspend" and not exists(Device.lid_save), "lid setting restored on exit")

print("== other systems (ROCKNIX and other systemd systems): logind handles the lid")
Device._backend, Device._has = nil, nil
Device.systemd_dir = "/tmp"
Device.logind_conf = "/tmp/logind.conf"
os.execute("rm -rf /tmp/logind.conf.d; mkdir -p /tmp/logind.conf.d")
local lf = io.open("/tmp/logind.conf", "w"); lf:write("[Login]\nHandleLidSwitch=suspend\n"); lf:close()
Device.capture = function(c)
    if c:match("^command %-v") then
        local name = c:match("(%S+)$")
        if name:match("^batocera") then return "" end -- not Knulli
        return "/usr/bin/" .. name
    end
    if c:match("systemd%-inhibit") then table.insert(cmds, c); return "4242" end
    return ""
end
cmds = {}
io.open(EVDEV, "w"):close()
item("bitewing_playall").callback(); sleep(0.7)
check(Device:backend() == "systemd", "detects a systemd system")
check(ran("systemd%-inhibit %-%-what=handle%-lid%-switch") and Device.lid_taken, "takes the lid with a systemd inhibitor lock")
check(not ran("batocera"), "no Knulli commands on other systems")
hw_event(EV_SW, 0, 1); tick(4) -- SW_LID closed (how mainline kernels report the lid)
check(ran("/sys/class/backlight") and ran("echo 0 >"), "lid closed while playing: backlight off")
check(ran("systemd%-inhibit %-%-what=idle"), "idle sleep held off while music plays")
press("F11"); sleep(0.3)
tick(124)
check(ran("systemctl suspend"), "paused a minute with the lid shut: sleeps the systemd way")
check(ran("pkill %-P 4242"), "idle lock released once the music is paused")
hw_event(EV_SW, 0, 0); tick(1)
check(ran("cat /tmp/bitewing%-backlight >"), "lid opened: backlight put back")
lf = io.open("/tmp/logind.conf", "w"); lf:write("HandleLidSwitch=ignore\n"); lf:close()
check(Device:originalLidMode() == "none", "follows logind's HandleLidSwitch=ignore")
lf = io.open("/tmp/logind.conf.d/50-power.conf", "w"); lf:write("HandleLidSwitch=poweroff\n"); lf:close()
check(Device:originalLidMode() == "shutdown", "drop-in files override logind.conf")
-- Docked / charging, as logind decides it.
Device.hdmi_state_file = "/nonexistent"
Device.drm_dir = "/tmp/fakedrm"
Device.power_dir = "/tmp/fakepower"
os.execute("rm -rf /tmp/fakedrm /tmp/fakepower; mkdir -p /tmp/fakedrm/card0-DSI-1 /tmp/fakedrm/card0-HDMI-A-1 /tmp/fakepower/ac /tmp/fakepower/battery")
local function put(path, text) local w = io.open(path, "w"); w:write(text); w:close() end
put("/tmp/fakedrm/card0-DSI-1/status", "connected\n")
put("/tmp/fakedrm/card0-HDMI-A-1/status", "disconnected\n")
put("/tmp/fakepower/ac/type", "Mains\n"); put("/tmp/fakepower/ac/online", "0\n")
put("/tmp/fakepower/battery/type", "Battery\n")
check(not Device:docked(), "built-in screen only: not docked")
put("/tmp/fakedrm/card0-HDMI-A-1/status", "connected\n")
check(Device:docked() and Device:originalLidMode() == "none", "HDMI connected: logind ignores the lid by default (HandleLidSwitchDocked)")
put("/tmp/fakedrm/card0-HDMI-A-1/status", "disconnected\n")
lf = io.open("/tmp/logind.conf.d/60-ac.conf", "w"); lf:write("HandleLidSwitchExternalPower=ignore\n"); lf:close()
check(Device:originalLidMode() == "shutdown", "on battery: HandleLidSwitch")
put("/tmp/fakepower/ac/online", "1\n")
check(Device:originalLidMode() == "none", "plugged in to charge: HandleLidSwitchExternalPower")
put("/tmp/fakepower/ac/online", "0\n")
Device.logind_dropin_dirs = { "/tmp/run-logind.conf.d", "/tmp/logind.conf.d" }
os.execute("mkdir -p /tmp/run-logind.conf.d")
put("/tmp/run-logind.conf.d/70-run.conf", "HandleLidSwitch=suspend\n")
check(Device:originalLidMode() == "suspend", "drop-ins in /run count too, in file-name order")
os.remove("/tmp/run-logind.conf.d/70-run.conf")
put("/tmp/run-logind.conf.d/50-power.conf", "HandleLidSwitch=ignore\n")
check(Device:originalLidMode() == "shutdown", "for the same file name, /etc wins over /run")
cmds = {}
item("bitewing_stop").callback(); sleep(0.5)
check(ran("kill 4242") and not Device.lid_taken, "stopping the music releases the lid lock")
-- Run the backlight commands for real against a fake backlight.
os.execute("rm -rf /tmp/fakebl /tmp/bitewing-backlight; mkdir -p /tmp/fakebl/panel && echo 180 > /tmp/fakebl/panel/brightness")
Device.backlight_dir = "/tmp/fakebl"
os.execute(Device:sysfsScreen(false))
check(slurp("/tmp/fakebl/panel/brightness"):match("^0") and slurp("/tmp/bitewing-backlight"):match("^180"), "backlight off saves the brightness")
os.execute(Device:sysfsScreen(false))
check(slurp("/tmp/bitewing-backlight"):match("^180"), "turning it off twice keeps the real brightness")
os.execute(Device:sysfsScreen(true))
check(slurp("/tmp/fakebl/panel/brightness"):match("^180") and not exists("/tmp/bitewing-backlight"), "backlight on restores it")

print("== errors")
local Player_dir = "/nonexistent"
plugin:showBrowser(Player_dir)
check(UIManager.last().kind == "infomessage", "missing folder shows a message")

print(string.format("\n%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
