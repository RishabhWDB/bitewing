package.path = "/plugin/?.lua;/stubs/?.lua;/ko/frontend/?.lua;" .. package.path
local UIManager = require("ui/uimanager")
local Mpv = require("bitewing_mpvipc")
local pass, fail = 0, 0
local function check(cond, msg)
    if cond then pass = pass + 1; print("  ok   " .. msg) else fail = fail + 1; print("  FAIL " .. msg) end
end
local function sleep(s) os.execute("sleep " .. s) end

print("== load plugin")
local Bitewing = dofile("/plugin/main.lua")
local registered
local plugin = Bitewing:new{ ui = { menu = { registerToMainMenu = function(_, w) registered = w end } } }
check(registered == plugin, "registers with the main menu")
check(io.open("resources/icons/mdlight/appbar.music.svg") ~= nil, "tab icon copied into KOReader icons")
check(require("dispatcher").actions.bitewing_toggle ~= nil, "dispatcher actions registered")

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
check(#music == 13, "tab has 13 entries")
local function item(id) for _, it in ipairs(music) do if it.id == id then return it end end error("no item " .. id) end
local function now() return item("bitewing_now").text_func() end

print("== settings: choose music folder")
local settings_item = item("bitewing_settings")
settings_item.sub_item_table[1].callback(nil)
local chooser = UIManager.last()
check(chooser.kind == "pathchooser" and chooser.select_file == false, "folder chooser opens")
chooser.onConfirm("/music")
check(settings_item.sub_item_table[1].text_func() == "Music folder: /music", "music folder saved")

print("== playback")
check(now() == "Nothing playing", "idle status: " .. now())
item("bitewing_playall").callback()
sleep(1)
check(now() == "Playing: Alpha One – Test Artist", "play all starts first track: " .. now())
item("bitewing_next").callback(); sleep(0.7)
check(now() == "Playing: Alpha Two – Test Artist", "next: " .. now())
item("bitewing_prev").callback(); sleep(0.7)
check(now() == "Playing: Alpha One – Test Artist", "prev: " .. now())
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
check(type(pos) == "number" and pos < 3 and now():match("Alpha One"), "prev after 3 s restarts track (pos " .. tostring(pos) .. ")")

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
check(d.kind == "buttondialog" and d.title:match("Alpha One") and d.title:match("Test Artist — Album A") and d.title:match("track 1 of 5"), "dialog shows track, artist, album, position")
check(d.title:match("L1 previous   ·   R1 next\nL2 music panel   ·   R2 play/pause"), "dialog shows button hints on two lines")
check(d.selected.x == 2 and d.selected.y == 1, "focus starts on Play/Pause")
d.buttons[1][3].callback()   -- Next
sleep(0.5); UIManager.runTasks(0.5)
local d2 = UIManager.last()
check(d.closed and d2 ~= d and d2.title:match("Alpha Two"), "Next button advances and dialog refreshes")
d2.buttons[4][3].callback()
check(d2.closed, "Close button closes the dialog")
UIManager.runTasks()
UIManager.tasks = {}

print("== browser")
plugin:showBrowser("/music")
local m = UIManager.last()
for i, it in ipairs(m.item_table) do print("     " .. i .. " " .. it.text) end
check(m.item_table[1].text == "Play all" and m.item_table[3].text == "Album A/" and m.item_table[3].mandatory == "2" and m.item_table[4].text == "Album B/", "lists folders like the file browser (with counts)")
check(m.title == "Music", "browser title")
local pl
for _, it in ipairs(m.item_table) do if it.mandatory == "playlist" then pl = it end end
check(pl ~= nil, "lists playlists")
m.item_table[4].callback()   -- open Album B
for i, it in ipairs(m.item_table) do print("     B" .. i .. " " .. it.text) end
check(m.title == "Music/Album B" and #m.item_table_stack == 1, "enters subfolder: " .. tostring(m.title))
m.item_table[4].callback()   -- second track of Album B
sleep(1)
check(m.closed and now():match("untagged song 10"), "tapping a track plays it (filename fallback): " .. now())
check(Mpv:command("get_property", "playlist-count") == 2, "queue = that folder")
pl.callback(); sleep(1)
check(now():match("Beta"), "playlist plays: " .. now())

print("== queue")
plugin:showQueue()
local q = UIManager.last()
for i, it in ipairs(q.item_table) do print("     " .. it.text) end
check(q.item_table[2].text == "2. first" and q.item_table[1].text == "1. Beta" and q.item_table[1].bold and q.item_table[1].mandatory == "now playing", "current song is bold + marked")
q.item_table[2].callback(); sleep(0.7)
check(q.closed and now():match("Alpha One"), "selecting from queue jumps: " .. now())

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

print("== stop + resume where you left off")
item("bitewing_playall").callback(); sleep(0.5)
item("bitewing_next").callback(); sleep(0.5)
Mpv:command("seek", 12, "absolute"); sleep(0.5)
item("bitewing_stop").callback(); sleep(0.5)
check(not Mpv:isRunning(), "stop quits mpv")
check(now() == "Nothing playing", "status after stop")
check(item("bitewing_stop").enabled_func() == false, "stop greyed out when not playing")
item("bitewing_toggle").callback(); sleep(1.5)
local t = Mpv:command("get_property", "time-pos")
check(now():match("Alpha Two") and type(t) == "number" and t >= 11 and t < 16, "play resumes same track at ~12 s (" .. tostring(t) .. ")")
UIManager.runTasks()
item("bitewing_next").callback(); sleep(0.7)
t = Mpv:command("get_property", "time-pos")
check(type(t) == "number" and t < 3, "next track after resume starts at 0 (" .. tostring(t) .. ")")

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
check(now():match("Alpha Two") and #got == 0, "R1 = next song, and KOReader doesn't also see the key: " .. now())
press("F8"); sleep(0.7)
check(now():match("Alpha One"), "L1 = previous song: " .. now())
press("F11"); sleep(0.3)
check(now():match("^Paused"), "R2 = pause: " .. now())
press("F11"); sleep(0.3)
check(now():match("^Playing"), "R2 = play again")
UIManager.runTasks()
local toast = UIManager.last()
check(toast.kind == "notification" and toast.toast and toast.text:match("Alpha One"), "toast shows the song: " .. tostring(toast.text))
local n = 0; for _, e in ipairs(UIManager._window_stack) do if e.widget.toast then n = n + 1 end end
check(n == 1, "rapid presses show one toast, not a pile (" .. n .. ")")
UIManager:close(toast)
UIManager:sendEvent(Event:new("KeyRepeat", Key:new("F9", {}))); sleep(0.5)
check(now():match("Alpha One"), "holding R1 does not skip songs")
press("F10")
local panel = UIManager.last()
check(panel.kind == "buttondialog", "L2 opens the music panel")
press("F9"); sleep(0.5); UIManager.runTasks(0.5)
local panel2 = UIManager.last()
check(now():match("Alpha Two") and panel2.kind == "buttondialog" and panel2.title:match("Alpha Two"), "R1 inside the panel skips and the panel updates")
press("F10")
check(UIManager.last() == reader, "L2 again closes the panel")
-- Works on top of other KOReader screens too (e.g. a list or a dialog).
local list = { kind = "list", layout = { { "a" }, { "b" } }, selected = { x = 1, y = 1 }, onKeyPress = reader.onKeyPress }
UIManager:show(list)
press("F8"); sleep(0.7)
check(now():match("Alpha One") and #got == 0, "shoulders control music over other screens too")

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
check(item("bitewing_prev").text_func() == "Previous song", "menu label drops the hint when no button does it")
sb[5].callback(nil)
check(sb[1].text_func() == "L1: Previous song", "reset to defaults")
UIManager:close(reader)

print("== KOReader exit")
plugin:onExit(); sleep(0.5)
check(not Mpv:isRunning(), "mpv stops when KOReader exits")

print("== errors")
local Player_dir = "/nonexistent"
plugin:showBrowser(Player_dir)
check(UIManager.last().kind == "infomessage", "missing folder shows a message")

print(string.format("\n%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
