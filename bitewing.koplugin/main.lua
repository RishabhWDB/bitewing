--[[
Bitewing: a music player tab for KOReader.

Adds a "Music" tab to KOReader's top menu (in the reader and in the file
browser). Music plays through the system's mpv while you read, and stops when
KOReader closes. Playback position is remembered for next time.

Your music is organised by folders: <music>/Albums/<album>/<songs>. Song and
album names come from the file and folder names; tags are only a fallback.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local FocusManager = require("ui/widget/focusmanager")
local InfoMessage = require("ui/widget/infomessage")
local Key = require("device/key")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local Notification = require("ui/widget/notification")
local PluginShare = require("pluginshare")
local PathChooser = require("ui/widget/pathchooser")
local Size = require("ui/size")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Device = require("bitewing_device")
local Library = require("bitewing_library")
local Mpv = require("bitewing_mpvipc")

local PLUGIN_DIR = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "plugins/bitewing.koplugin"
local QUEUE_FILE = "/tmp/bitewing-queue.m3u"
local TAB = "bitewing"

---------------------------------------------------------------------------
-- Tab icon: KOReader looks icons up by name in resources/icons/mdlight.
---------------------------------------------------------------------------
local TAB_ICON = "appbar.music"
do
    local target = "resources/icons/mdlight/" .. TAB_ICON .. ".svg"
    if lfs.attributes(target, "mode") ~= "file" then
        local src = io.open(PLUGIN_DIR .. "/icons/" .. TAB_ICON .. ".svg", "rb")
        if src then
            local data = src:read("*a")
            src:close()
            local dst = io.open(target, "wb")
            if dst then
                dst:write(data)
                dst:close()
            end
        end
    end
    if lfs.attributes(target, "mode") ~= "file" then
        TAB_ICON = "appbar.tools" -- read-only install: fall back to a stock icon
    end
end

---------------------------------------------------------------------------
-- Add the Music tab to both top menus (reader + file browser), once.
---------------------------------------------------------------------------
local TAB_ITEMS = {
    "bitewing_now",
    "----------------------------",
    "bitewing_toggle",
    "bitewing_next",
    "bitewing_prev",
    "bitewing_volume",
    "----------------------------",
    "bitewing_albums",
    "bitewing_browse",
    "bitewing_playall",
    "bitewing_shuffleall",
    "bitewing_queue",
    "----------------------------",
    "bitewing_shuffle",
    "bitewing_repeat",
    "bitewing_stop",
    "----------------------------",
    "bitewing_settings",
}

local function inject_tab(order)
    if order[TAB] then return end
    order[TAB] = TAB_ITEMS
    local buttons = order["KOMenu:menu_buttons"]
    local pos = #buttons + 1
    for i, id in ipairs(buttons) do
        if id == "main" then pos = i end -- right before the last (main) tab
    end
    table.insert(buttons, pos, TAB)
end
inject_tab(require("ui/elements/reader_menu_order"))
inject_tab(require("ui/elements/filemanager_menu_order"))

---------------------------------------------------------------------------
-- Player: shared by every plugin instance (reader and file browser are
-- separate instances, but there is only one mpv).
---------------------------------------------------------------------------
local Buttons -- the shoulder-button handler, defined further down
local is_shown -- defined with the buttons
local open_list -- defined with the lists

local Player = {
    settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/bitewing.lua"),
    -- The play queue has its own file: it can hold thousands of songs and
    -- only needs writing when it changes, unlike the position.
    queue_settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/bitewing-queue.lua"),
    autosave_scheduled = false,
}

-- Default music folder (the installer uses the same rule):
--   1. /userdata/music on Knulli / Batocera,
--   2. a music folder next to the ports folder KOReader lives in
--      (e.g. /roms/music on ROCKNIX/ArkOS, /mnt/mmc/music on muOS),
--   3. a few other usual places, else (2) even if it doesn't exist yet.
local function ports_base()
    local dir = PLUGIN_DIR:gsub("^%./", "")
    if dir:sub(1, 1) ~= "/" then dir = (lfs.currentdir() or "") .. "/" .. dir end
    -- <base>/ports/koreader/koreader/plugins/bitewing.koplugin
    local base = dir:match("^(.*)/[^/]+/[^/]+/[^/]+/plugins/[^/]+$")
    if base == "" then base = nil end
    return base
end

local function default_music_dir()
    for _i, d in ipairs({ "/userdata/music", "/userdata/Music" }) do
        if Library.isDir(d) then return d end
    end
    local base = ports_base()
    if base then
        for _i, name in ipairs({ "music", "Music", "MUSIC" }) do
            if Library.isDir(base .. "/" .. name) then return base .. "/" .. name end
        end
    end
    for _i, d in ipairs({ "/userdata/roms/music", "/roms/music", "/storage/roms/music",
                         "/mnt/mmc/music", "/mnt/sdcard/music", "/mnt/SDCARD/Music" }) do
        if Library.isDir(d) then return d end
    end
    local home = os.getenv("HOME")
    if home and Library.isDir(home .. "/Music") then return home .. "/Music" end
    if Library.isDir("/userdata") then return "/userdata/music" end
    return base and (base .. "/music") or "/userdata/music"
end
Player.defaultMusicDir = default_music_dir -- for the tests

function Player:get(key, default) return self.settings:readSetting(key, default) end
function Player:set(key, value)
    self.settings:saveSetting(key, value)
    self.settings:flush()
end

function Player:musicDir() return self:get("music_dir") or default_music_dir() end
function Player:volume() return self:get("volume", 70) end
function Player:shuffleOn() return self:get("shuffle", false) end
function Player:repeatMode() return self:get("repeat", "all") end
function Player:resumeOn() return self:get("resume", true) end

function Player:isRunning() return Mpv:isRunning() end

function Player:showError(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
end

--- Starts mpv if needed. Returns true or shows an error and returns false.
function Player:ensure()
    if Mpv:isRunning() then return true end
    local ok, err = Mpv:start(PLUGIN_DIR, self:volume())
    if not ok then
        self:showError(T(_("Could not start the music player.\n\n%1"), err or ""))
        return false
    end
    self:applyRepeat()
    self:scheduleAutosave()
    self:startWatch()
    return true
end

function Player:applyRepeat()
    local mode = self:repeatMode()
    Mpv:request({
        { "set_property", "loop-playlist", mode == "all" and "inf" or "no" },
        { "set_property", "loop-file", mode == "one" and "inf" or "no" },
    })
end

--- A random whole number from 1 to n. (LuaJIT's math.random gives the same
--- numbers every time KOReader starts unless something seeds it.)
local function random_index(n)
    local f = io.open("/dev/urandom", "rb")
    local b = f and f:read(4)
    if f then f:close() end
    if b and #b == 4 then
        local v = ((b:byte(1) * 256 + b:byte(2)) * 256 + b:byte(3)) * 256 + b:byte(4)
        return v % n + 1
    end
    return math.random(n)
end

--- Starts the song at queue position `pos` (0-based, `path`), and waits
--- until mpv is really opening it (at most ~3 s). An mpv started a moment
--- ago may still be setting itself up (loading its scripts), and once ready
--- it goes back to song 1, so then it is told again.
local function start_song(pos, path)
    local told = 0
    for _i = 1, 60 do
        local p = Mpv:getProperties({ "playlist-pos", "path" })
        if not p then return end -- mpv is gone
        if p["playlist-pos"] == pos and p.path == path then return end
        -- (Right after a switch mpv still names the old song for a moment:
        -- only the position says whether it went elsewhere.)
        if p["playlist-pos"] ~= pos then
            if told >= 3 then return end -- the song won't open: leave it to mpv
            told = told + 1
            local ok = Mpv:command("playlist-play-index", pos)
            if not ok then Mpv:command("set_property", "playlist-pos", pos) end
        end
        Mpv.sleep(50)
    end
end

--- Replaces the queue with `paths` and starts playing at `index` (1-based).
--- opts.shuffle: true/false to choose (and remember) shuffle, nil to follow
--- the Shuffle setting. opts.keep_order: play `paths` exactly as given.
--- opts.random_start: with shuffle, start on a random song (else `index`).
function Player:playList(paths, index, opts)
    opts = opts or {}
    if not paths or #paths == 0 then
        self:showError(T(_("No music found in:\n%1\n\nCopy songs to that folder, or pick another one in Music → Settings."),
            self:musicDir()))
        return false
    end
    index = index or 1
    local shuffle = opts.shuffle
    if opts.keep_order then
        shuffle = false
    elseif shuffle == nil then
        shuffle = self:shuffleOn()
    else
        -- "Play album" / "Shuffle album": the Shuffle setting follows, so the
        -- panel and the menu always show what is really happening.
        self:set("shuffle", shuffle)
    end
    if shuffle and opts.random_start and #paths > 1 then
        index = random_index(#paths)
    end
    if not self:ensure() then return false end
    local f = io.open(QUEUE_FILE, "w")
    if not f then
        self:showError(_("Could not write the play queue to /tmp."))
        return false
    end
    for _i, p in ipairs(paths) do f:write(p, "\n") end
    f:close()

    local wanted = paths[index]
    Mpv:request({
        { "set_property", "pause", true },
        { "loadlist", QUEUE_FILE, "replace" },
    })
    -- The queue in album order: what turning Shuffle off goes back to
    -- (for a resumed shuffled queue, its saved album order).
    self.loaded_order = opts.order or paths
    if shuffle and #paths > 1 then
        -- Let mpv shuffle, so turning Shuffle off later puts the songs back in
        -- order. The chosen song goes first.
        Mpv:command("playlist-shuffle")
        local p = Mpv:getProperties({ "playlist" })
        for i, e in ipairs(p and p.playlist or {}) do
            if e.filename == wanted then
                if i > 1 then Mpv:command("playlist-move", i - 1, 0) end
                break
            end
        end
        index = 1
    end
    start_song(index - 1, wanted)
    if opts.start_time and opts.start_time > 1 then
        -- Resume: open the song paused, jump to the saved spot, then play.
        -- (Not mpv's "start" option: that applies to every song mpv opens
        -- until it is cleared, so skipping right away, or a song that ends
        -- at once, would start the next songs at the same spot.)
        self:seekWhenLoaded(index - 1, wanted, math.floor(opts.start_time), opts.paused == true)
    else
        Mpv:command("set_property", "pause", opts.paused == true)
    end
    self:saveState()
    return true
end

--- Seeks to `time` in the song at queue position `pos` (0-based, `path`)
--- as soon as mpv has opened it, then plays (unless `stay_paused`). Gives
--- up if another song was picked meanwhile.
function Player:seekWhenLoaded(pos, path, time, stay_paused)
    local function play()
        if not stay_paused then Mpv:command("set_property", "pause", false) end
    end
    local function try()
        local p = Mpv:getProperties({ "playlist-pos", "path", "time-pos" })
        if not p then return true end -- mpv is gone
        -- (mpv's "path" still names the old song for a moment after a
        -- switch, but "playlist-pos" changes at once.)
        if p["playlist-pos"] ~= pos then play(); return true end -- skipped
        if p.path ~= path or type(p["time-pos"]) ~= "number" then return false end
        Mpv:command("seek", time, "absolute")
        play()
        return true
    end
    -- A local file usually opens within a few milliseconds.
    for _i = 1, 10 do
        if try() then return end
        Mpv.sleep(50)
    end
    local tries = 0
    local function later()
        tries = tries + 1
        if try() then return end
        if tries >= 25 then play(); return end -- not open after 5 s: play from the start
        UIManager:scheduleIn(0.2, later)
    end
    UIManager:scheduleIn(0.2, later)
end

function Player:playPath(path, index)
    if Library.isDir(path) then
        return self:playList(Library.scan(path), index)
    elseif Library.isPlaylist(path) then
        return self:playList(Library.readPlaylist(path), index)
    end
    return self:playList({ path }, 1)
end

function Player:playAll(shuffle)
    return self:playList(Library.scan(self:musicDir()), 1, { shuffle = shuffle, random_start = shuffle })
end

--- Status table, or nil when mpv is not running.
function Player:status()
    if not Mpv:isRunning() then return nil end
    local p = Mpv:getProperties({ "idle-active", "pause", "media-title", "metadata", "path",
        "time-pos", "duration", "playlist-pos", "playlist-count", "volume" })
    if not p then return nil end
    local md = {}
    for k, v in pairs(p.metadata or {}) do md[tostring(k):lower()] = v end
    local function tag(v) return type(v) == "string" and v ~= "" and v or nil end
    local path = p.path
    -- Names come from the folders: the file name is the song, its folder the
    -- album. Tags are only used when those say nothing.
    local title, album
    if path then
        title = Library.songName(path)
        if Library.isGenericName(path) then title = tag(md.title) or title end
        album = Library.albumName(path, self:musicDir())
    end
    title = title or tag(md.title) or p["media-title"]
    album = album or tag(md.album)
    local state = "playing"
    if p["idle-active"] or not path then
        state = "stopped"
    elseif p.pause then
        state = "paused"
    end
    return {
        state = state,
        title = title or "",
        album = album or "",
        path = path,
        position = p["time-pos"],
        duration = p.duration,
        index = (p["playlist-pos"] or -1) + 1,
        count = p["playlist-count"] or 0,
        volume = p.volume or self:volume(),
    }
end

--- The saved play queue (a list of paths), or {}.
function Player:savedQueue()
    local q = self.queue_settings:readSetting("queue")
    if type(q) ~= "table" then q = self:get("last_queue") end -- saved by Bitewing 0.3
    return type(q) == "table" and q or {}
end

function Player:hasSavedQueue()
    return #self:savedQueue() > 0
end

function Player:resume()
    local q = self:savedQueue()
    local existing, index, found, here = {}, 1, false, {}
    local wanted = self:get("last_index", 1)
    for i, p in ipairs(q) do
        if lfs.attributes(p, "mode") == "file" then
            table.insert(existing, p)
            here[p] = true
            if i == wanted then index, found = #existing, true end
        end
    end
    if #existing == 0 then return self:playAll() end
    -- Only seek if the song we stopped in is still there (songs before it
    -- may have been deleted, which shifts its place in the queue).
    local opts = { start_time = found and self:get("last_time", 0) or 0 }
    -- A shuffled queue also has its album order saved.
    local order = self.queue_settings:readSetting("order")
    local album_order
    if type(order) == "table" then
        album_order = {}
        for _i, p in ipairs(order) do
            if here[p] then table.insert(album_order, p) end
        end
        if #album_order ~= #existing then album_order = nil end
    end
    -- Shuffle may have been switched while nothing played: follow it.
    if album_order and self:shuffleOn() then
        -- Shuffled, and still meant to be: the same queue.
        opts.keep_order, opts.order = true, album_order
    elseif album_order then
        -- Shuffle was turned off: album order, from the same song.
        local song = existing[index]
        for i, p in ipairs(album_order) do
            if p == song then index = i; break end
        end
        existing, opts.keep_order = album_order, true
    elseif not self:shuffleOn() then
        opts.keep_order = true
    end
    -- (Shuffle was turned on: playList shuffles, the same song first.)
    return self:playList(existing, index, opts)
end

function Player:toggle()
    local st = self:status()
    if not st or st.state == "stopped" then
        if st and st.count > 0 then
            return Mpv:command("playlist-play-index", 0) and Mpv:command("set_property", "pause", false)
        end
        if self:resumeOn() and self:hasSavedQueue() then return self:resume() end
        return self:playAll()
    end
    Mpv:command("cycle", "pause")
end

function Player:next()
    if not self:isRunning() then return self:toggle() end
    if not Mpv:command("playlist-next") then
        -- At the end with repeat off: go back to the start.
        Mpv:command("playlist-play-index", 0)
    end
end

function Player:prev()
    if not self:isRunning() then return self:toggle() end
    local pos = Mpv:command("get_property", "time-pos")
    if type(pos) == "number" and pos > 3 then
        Mpv:command("seek", 0, "absolute")
    elseif not Mpv:command("playlist-prev") then
        Mpv:command("seek", 0, "absolute")
    end
end

-- Above 100% mpv amplifies the music (a small speaker needs it). Very loud
-- songs can distort near the top.
local MAX_VOLUME = 150

function Player:setVolume(v)
    v = math.max(0, math.min(MAX_VOLUME, math.floor(v + 0.5)))
    self:set("volume", v)
    if self:isRunning() then Mpv:command("set_property", "volume", v) end
end

function Player:changeVolume(delta)
    local st = self:status()
    self:setVolume((st and st.volume or self:volume()) + delta)
end

function Player:setShuffle(on)
    self:set("shuffle", on)
    local st = self:status()
    if st and st.count > 1 then
        if on then
            -- Shuffle, then put the current song first so every other song
            -- still comes up next (even with Repeat off).
            Mpv:command("playlist-shuffle")
            local pos = Mpv:command("get_property", "playlist-pos")
            if type(pos) == "number" and pos > 0 then Mpv:command("playlist-move", pos, 0) end
        elseif not self:restoreOrder() then
            Mpv:command("playlist-unshuffle")
        end
    end
end

--- Puts the queue back in album order around the song that is playing,
--- which keeps playing. Works for a resumed queue too (mpv's own
--- playlist-unshuffle only knows about shuffles it did itself), and takes
--- three commands however long the queue is.
function Player:restoreOrder()
    local order = self.loaded_order
    local p = Mpv:getProperties({ "playlist", "playlist-pos" })
    if type(order) ~= "table" or not p or type(p.playlist) ~= "table" or #p.playlist ~= #order then return false end
    local pos = p["playlist-pos"]
    if type(pos) ~= "number" or pos < 0 then return false end
    local current = p.playlist[pos + 1].filename
    local at
    for i, path in ipairs(order) do
        if path == current then at = i; break end
    end
    if not at then return false end
    local f = io.open(QUEUE_FILE, "w")
    if not f then return false end
    for i, path in ipairs(order) do
        if i ~= at then f:write(path, "\n") end
    end
    f:close()
    -- playlist-clear keeps the playing song (now first); the others follow
    -- in album order; then the playing song moves to its place.
    Mpv:request({
        { "playlist-clear" },
        { "loadlist", QUEUE_FILE, "append" },
        { "playlist-move", 0, at },
    })
    return true
end

function Player:setRepeat(mode)
    self:set("repeat", mode)
    if self:isRunning() then self:applyRepeat() end
end

local function same_list(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

--- Remembers the queue, song and spot for "resume". Only writes what
--- changed (every write is a backup copy + fsync on the SD card).
function Player:saveState()
    if not Mpv:isRunning() then return end
    local p = Mpv:getProperties({ "playlist", "playlist-pos", "time-pos" })
    if not p or type(p.playlist) ~= "table" or #p.playlist == 0 then return end
    local q = {}
    for i, e in ipairs(p.playlist) do q[i] = e.filename end
    -- While shuffled, also the album order, so that turning Shuffle off
    -- after resuming still puts the songs back in order.
    local order = self.loaded_order
    if not self:shuffleOn() or type(order) ~= "table" or #order ~= #q or same_list(order, q) then
        order = nil
    end
    local saved_order = self.queue_settings:readSetting("order")
    if not same_list(q, self.queue_settings:readSetting("queue"))
            or (order or saved_order) and not same_list(order, saved_order) then
        self.queue_settings:saveSetting("queue", q)
        if order then
            self.queue_settings:saveSetting("order", order)
        else
            self.queue_settings:delSetting("order")
        end
        self.queue_settings:flush()
    end
    local index = (p["playlist-pos"] or 0) + 1
    local time = math.floor(p["time-pos"] or 0)
    if index ~= self:get("last_index") or time ~= self:get("last_time") or self:get("last_queue") ~= nil then
        self.settings:delSetting("last_queue") -- moved to bitewing-queue.lua
        self.settings:saveSetting("last_index", index)
        self.settings:saveSetting("last_time", time)
        self.settings:flush()
    end
end

function Player:scheduleAutosave()
    if self.autosave_scheduled then return end
    self.autosave_scheduled = true
    local function tick()
        if Mpv:isRunning() then
            self:saveState()
            UIManager:scheduleIn(20, tick)
        else
            self.autosave_scheduled = false
        end
    end
    UIManager:scheduleIn(20, tick)
end

function Player:stop()
    self:saveState()
    Mpv:quit()
    self:endWatch()
end

---------------------------------------------------------------------------
-- Lid, headphones and auto-sleep (see bitewing_device.lua)
--
--  * Lid closed while music plays: the screen turns off, music keeps going,
--    and the shoulder buttons (reachable with the lid shut) still work.
--    Lid opened: the screen comes back.
--  * Lid closed with nothing playing (or music paused for a minute with the
--    lid shut): the system's normal lid action, suspend by default.
--  * Headphones pulled out: music pauses.
---------------------------------------------------------------------------
local IDLE_BEFORE_LID_ACTION = 60 -- seconds paused with the lid shut

local Watch = {
    running = false,
    ticks = 0,
    lid_closed = false,
    screen_off = false,
    muted = false,
    acted = false,
    idle = 0,
}
Player.watch = Watch

function Player:lidOn() return self:get("lid_keeps_playing", true) end

--- While music plays, keeps both the system (Knulli's battery saver,
--- systemd's idle) and KOReader's own autosuspend from putting the device to
--- sleep. (KOReader suspends after 15 minutes without a button press, and
--- on PortMaster that leaves its "Press F2 to resume" screensaver up.)
function Player:stayAwake(on)
    Device:keepAwake(on)
    if on and not PluginShare.pause_auto_suspend then
        PluginShare.pause_auto_suspend = true
        Watch.holds_autosuspend = true
    elseif not on and Watch.holds_autosuspend then
        -- (Only if Bitewing paused it: another plugin may need it paused.)
        PluginShare.pause_auto_suspend = false
        Watch.holds_autosuspend = false
    end
end

function Player:startWatch()
    if Watch.running then return end
    Watch.running = true
    Watch.ticks = 0
    Watch.stream_checked = false
    Watch.generation = (Watch.generation or 0) + 1
    local generation = Watch.generation
    local ok, err = pcall(function()
        Device.koreader_pid = Mpv.koreader_pid
        Device:open()
        if self:lidOn() and Device.has_lid then Device:takeLid(Mpv.koreader_pid) end
    end)
    if not ok then logger.warn("Bitewing: device setup failed:", err) end
    local function tick()
        if not Watch.running or Watch.generation ~= generation then return end
        if not Mpv:isRunning() then
            self:endWatch()
            return
        end
        local tick_ok, tick_err = pcall(self.watchTick, self)
        if not tick_ok then logger.warn("Bitewing: watch failed:", tick_err) end
        UIManager:scheduleIn(0.5, tick)
    end
    UIManager:scheduleIn(0.5, tick)
end

function Player:endWatch()
    if not Watch.running and not Device.lid_taken and not Device.awake then return end
    Watch.running = false
    pcall(function()
        self:stayAwake(false)
        Device:releaseLid()
        if Watch.screen_off then Device:screenOn() end
        if Watch.muted then Device:muteSystem(false) end
        Device:closeAll()
    end)
    Watch.screen_off, Watch.muted, Watch.lid_closed, Watch.acted, Watch.idle = false, false, false, false, 0
    Watch.locked, Watch.l2_at = false, nil
end

--- PipeWire (and PulseAudio) keep a volume for each app's sound, apart from
--- the system volume, and may give Bitewing's less than 100% (a default for
--- new streams, or one remembered from before). Bitewing then sounds quieter
--- than games at the same system volume. Puts it back to 100%, once each time
--- mpv starts, and notes in KOReader's log what it found. (Not through ALSA:
--- there mpv's "ao-volume" is the system volume, which is the user's.)
function Player:checkStreamVolume()
    local p = Mpv:getProperties({ "current-ao", "ao-volume" })
    if not p then return end
    local ao, vol = p["current-ao"], p["ao-volume"]
    if ao == nil then return end -- no sound output yet: try again later
    if (ao ~= "pipewire" and ao ~= "pulse") then
        Watch.stream_checked = true
        logger.warn("Bitewing: music plays through", ao)
        return
    end
    if type(vol) ~= "number" then return end
    Watch.stream_checked = true
    logger.warn("Bitewing: music plays through", ao, "at a stream volume of", vol, "%")
    if vol < 99.5 then
        Mpv:command("set_property", "ao-volume", 100)
    end
end

--- Cheaper than status(): the watch asks every 2 seconds.
function Player:isPlaying()
    if not Mpv:isRunning() then return false end
    local p = Mpv:getProperties({ "idle-active", "pause", "path" })
    return p ~= nil and p.path ~= nil and not p["idle-active"] and not p.pause
end

function Player:watchTick()
    for _i, ev in ipairs(Device:poll()) do
        if ev == "hp_out" then
            if self:get("pause_on_unplug", true) and self:isPlaying() then
                Mpv:command("set_property", "pause", true)
                Watch.unplug_paused_at = Watch.ticks
                Buttons:toast(_("Headphones unplugged. Music paused."), 3)
            end
        elseif ev == "hp_in" then
            -- A jack can flicker "out, in" while a plug goes in: if we paused
            -- for that a moment ago, carry on playing.
            if Watch.unplug_paused_at and Watch.ticks - Watch.unplug_paused_at <= 2 then
                Mpv:command("set_property", "pause", false)
                if is_shown(Buttons.last_toast) then UIManager:close(Buttons.last_toast) end
            end
            Watch.unplug_paused_at = nil
        elseif ev == "lid_close" then
            self:onLidClose()
        elseif ev == "lid_open" then
            self:onLidOpen()
        end
    end
    Watch.ticks = Watch.ticks + 1
    if Watch.ticks % 4 ~= 0 then return end -- the rest every 2 seconds
    local playing = self:isPlaying()
    self:stayAwake(playing)
    if playing and not Watch.stream_checked then
        local sv_ok, sv_err = pcall(self.checkStreamVolume, self)
        if not sv_ok then logger.warn("Bitewing: stream volume check failed:", sv_err) end
    end
    if playing and Watch.muted then
        -- Music was started again (shoulder button) after the lid muted the
        -- system: make it audible.
        Device:muteSystem(false)
        Watch.muted = false
    end
    if Watch.lid_closed and not Watch.acted then
        if playing then
            Watch.idle = 0
        else
            Watch.idle = Watch.idle + 2
            if Watch.idle >= IDLE_BEFORE_LID_ACTION then self:lidFallback() end
        end
    end
end

function Player:onLidClose()
    if not Device.lid_taken then return end -- the system handles the lid
    Watch.lid_closed, Watch.acted, Watch.idle = true, false, 0
    Watch.locked, Watch.l2_at = false, nil
    if self:isPlaying() then
        self:stayAwake(true)
        Device:screenOff()
        Watch.screen_off = true
    else
        self:lidFallback()
    end
end

-- What the system would have done on lid close (suspend, unless changed;
-- with a TV plugged in, just the built-in screen off).
function Player:lidFallback()
    Watch.acted = true
    local mode = Device:originalLidMode()
    if mode == "suspend" then
        self:saveState()
        self:stayAwake(false)
        Device:suspend(Watch.screen_off)
        Watch.screen_off = false
    elseif mode == "dispoff" then
        Device:screenOff()
        Device:muteSystem(true)
        Watch.screen_off, Watch.muted = true, true
    elseif mode == "screenoff" then
        -- Docked to a TV: only the built-in screen goes off.
        Device:screenOff()
        Watch.screen_off = true
    elseif mode == "shutdown" then
        self:saveState()
        Device:shutdown()
    end
end

function Player:onLidOpen()
    Watch.lid_closed, Watch.acted, Watch.idle = false, false, 0
    Watch.locked, Watch.l2_at = false, nil
    -- Always ask for the screen back: harmless if it is already on, and it
    -- covers waking up from a suspend that turned it off.
    if Device.lid_taken or Watch.screen_off then Device:screenOn() end
    if Watch.muted then Device:muteSystem(false) end
    Watch.screen_off, Watch.muted = false, false
end

---------------------------------------------------------------------------
-- Formatting helpers
---------------------------------------------------------------------------
local function fmt_time(sec)
    if type(sec) ~= "number" or sec < 0 then return "--:--" end
    sec = math.floor(sec)
    if sec >= 3600 then
        return string.format("%d:%02d:%02d", sec / 3600, (sec % 3600) / 60, sec % 60)
    end
    return string.format("%d:%02d", sec / 60, sec % 60)
end

local function now_playing_short(st)
    if not st or st.state == "stopped" then return _("Nothing playing") end
    local prefix = st.state == "paused" and _("Paused: ") or _("Playing: ")
    local line = st.title
    if st.album ~= "" then line = line .. " – " .. st.album end
    return prefix .. line
end

local function now_playing_long(st)
    if not st or st.state == "stopped" then
        return _("Nothing playing") .. "\n \n" .. _("Press Play to start your music.")
    end
    local who = st.album
    if who == "" then who = " " end
    local state = st.state == "paused" and _("Paused") or _("Playing")
    local info = T(_("%1  %2 / %3  ·  track %4 of %5  ·  vol %6%"),
        state, fmt_time(st.position), fmt_time(st.duration), st.index, st.count, math.floor(st.volume or 0))
    return st.title .. "\n" .. who .. "\n" .. info
end

local REPEAT_LABEL = { off = _("Off"), all = _("All songs"), one = _("Current song") }
local REPEAT_NEXT = { off = "all", all = "one", one = "off" }

---------------------------------------------------------------------------
-- Shoulder buttons
--
-- PortMaster's gptokeyb turns the gamepad into keyboard keys. Our installer
-- makes L1 / R1 / L2 / R2 send F8 / F9 / F10 / F11 (they used to send
-- Left / Right). Here those four keys become music buttons everywhere in
-- KOReader. To keep sideways navigation, the d-pad's left/right (F6/F7,
-- KOReader's "page" keys) moves focus sideways whenever the focused row has
-- something to the left or right (dialog buttons, the top-menu tabs, the
-- keyboard); otherwise it keeps turning pages, as before.
---------------------------------------------------------------------------
local SHOULDER_KEYS = { F8 = "L1", F9 = "R1", F10 = "L2", F11 = "R2" }
local SHOULDER_ORDER = { "L1", "R1", "L2", "R2" }
local SHOULDER_DEFAULTS = { L1 = "prev", R1 = "next", L2 = "panel", R2 = "toggle" }
local ACTIONS = {
    { id = "prev",    label = _("Previous song"),          short = _("previous") },
    { id = "next",    label = _("Next song"),              short = _("next") },
    { id = "toggle",  label = _("Play / pause"),           short = _("play/pause") },
    { id = "panel",   label = _("Show / hide music panel"), short = _("music panel") },
    { id = "volup",   label = _("Volume up"),              short = _("volume +") },
    { id = "voldown", label = _("Volume down"),            short = _("volume −") },
    { id = "none",    label = _("Nothing"),                short = nil },
}
local ACTION_BY_ID = {}
for _i, a in ipairs(ACTIONS) do ACTION_BY_ID[a.id] = a end

function Player:shoulderAction(button)
    local map = self:get("shoulder_map") or {}
    return map[button] or SHOULDER_DEFAULTS[button]
end

function Player:setShoulderAction(button, action)
    local map = {}
    for k, v in pairs(self:get("shoulder_map") or {}) do map[k] = v end
    map[button] = action
    self:set("shoulder_map", map)
end

--- Which button (if any) does `action`, e.g. "R1".
local function button_for(action)
    for _i, b in ipairs(SHOULDER_ORDER) do
        if Player:shoulderAction(b) == action then return b end
    end
end

--- "Next song" -> "Next song (R1)"
local function with_button(text, action)
    local b = button_for(action)
    return b and (text .. " (" .. b .. ")") or text
end

Buttons = {
    plugin = nil, -- the live plugin instance (reader or file browser)
    panel = nil,  -- the music panel, while it is open
}

local function window_stack()
    return UIManager._window_stack or {}
end

local function top_widget()
    local stack = window_stack()
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if not w.toast then return w end
    end
end

function is_shown(widget)
    if not widget then return false end
    for _i, entry in ipairs(window_stack()) do
        if entry.widget == widget then return true end
    end
    return false
end

-- Finds the focus-managed widget inside a shown window (dialogs are often
-- wrapped in a container or two), and tells whether its focused row has
-- more than one thing in it.
local function wants_sideways(w, depth)
    depth = depth or 0
    if type(w) ~= "table" or depth > 3 then return false end
    if type(w.layout) == "table" and type(w.selected) == "table" then
        local row = w.layout[w.selected.y]
        return type(row) == "table" and #row > 1
    end
    return wants_sideways(w[1], depth + 1)
end

local function is_reader_or_browser(w)
    local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok_r and ReaderUI.instance and w == ReaderUI.instance then return true end
    local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
    if ok_f and FileManager.instance and w == FileManager.instance then return true end
    return false
end

function Buttons:run(action)
    if action == "none" then return end
    if action == "panel" then
        if is_shown(self.last_toast) then UIManager:close(self.last_toast) end
        if is_shown(self.panel) then
            UIManager:close(self.panel)
            self.panel = nil
        elseif self.plugin then
            self.plugin:showNowPlaying()
        end
        return
    end
    if action == "toggle" then Player:toggle()
    elseif action == "next" then Player:next()
    elseif action == "prev" then Player:prev()
    elseif action == "volup" then Player:changeVolume(5)
    elseif action == "voldown" then Player:changeVolume(-5)
    end
    if is_shown(self.panel) then
        if self.refresh_panel then self.refresh_panel() end
    elseif Player:get("popups", true) then
        if action == "volup" or action == "voldown" then
            self:toast(T(_("Music volume: %1%"), Player:volume()), 1.5)
        else
            -- Give mpv a moment to open the new song before reading its name.
            UIManager:scheduleIn(0.35, function()
                self:toast(now_playing_short(Player:status()), 2.5)
            end)
        end
    end
end

-- Short beeps, made as tiny WAV files the first time they're needed: two
-- falling tones for "locked", two rising ones for "unlocked".
local SOUNDS = {
    lock = { 880, 587 },
    unlock = { 587, 880 },
}
local RATE, TONE, GAP, FADE = 22050, 0.09, 0.05, 0.008 -- Hz, seconds

local function le(n, bytes) -- little-endian unsigned integer
    local t = {}
    for i = 1, bytes do t[i] = string.char(n % 256); n = math.floor(n / 256) end
    return table.concat(t)
end

function Player:soundFile(name)
    local path = "/tmp/bitewing-" .. name .. ".wav"
    if lfs.attributes(path, "mode") == "file" then return path end
    local samples = {}
    local function add(v) -- v in -1..1, 16-bit signed
        local s = math.floor(v * 32767 + 0.5)
        if s < 0 then s = s + 65536 end
        samples[#samples + 1] = le(s, 2)
    end
    for i, freq in ipairs(SOUNDS[name]) do
        local n = math.floor(TONE * RATE)
        for k = 0, n - 1 do
            local t = k / RATE
            local env = math.min(1, t / FADE, (TONE - t) / FADE) -- no clicks
            add(0.5 * env * math.sin(2 * math.pi * freq * t))
        end
        if i < #SOUNDS[name] then
            for _k = 1, math.floor(GAP * RATE) do add(0) end
        end
    end
    local data = table.concat(samples)
    local f = io.open(path, "wb")
    if not f then return nil end
    f:write("RIFF", le(36 + #data, 4), "WAVE",
        "fmt ", le(16, 4), le(1, 2), le(1, 2), le(RATE, 4), le(RATE * 2, 4), le(2, 2), le(16, 2),
        "data", le(#data, 4), data)
    f:close()
    return path
end

--- Plays a short sound once, next to the music (PipeWire mixes the two).
--- Follows the music volume, but always audible and never amplified.
function Player:playSound(name)
    local path = self:soundFile(name)
    if not path then return end
    local vol = math.max(40, math.min(100, self:volume()))
    os.execute(string.format("sh '%s' --sound '%s' %d >/dev/null 2>&1 &",
        PLUGIN_DIR .. "/mpv-launch.sh", path, vol))
end

-- With the lid closed, L2 is the lock: pressed twice quickly it locks the
-- shoulder buttons (so a bag or pocket can't change the music), and twice
-- again unlocks them. Pressed once it does nothing. Opening the lid unlocks.
local DOUBLE_PRESS = 0.6 -- seconds between the two presses

function Buttons:press(button)
    local watch = Player.watch
    if watch.lid_closed then
        if button == "L2" then
            local now = Device.now()
            if watch.l2_at and now - watch.l2_at <= DOUBLE_PRESS then
                watch.l2_at = nil
                watch.locked = not watch.locked
                logger.info("Bitewing: shoulder buttons", watch.locked and "locked" or "unlocked")
                -- The screen is off: say it with a beep.
                Player:playSound(watch.locked and "lock" or "unlock")
            else
                watch.l2_at = now
            end
            return
        end
        if watch.locked then return end
    end
    return self:run(Player:shoulderAction(button))
end

-- One small KOReader notification at a time: a new one replaces the last.
function Buttons:toast(text, timeout)
    if is_shown(self.last_toast) then UIManager:close(self.last_toast) end
    self.last_toast = Notification:new{ text = text, timeout = timeout }
    UIManager:show(self.last_toast)
end

if not UIManager._bitewing_keys then
    UIManager._bitewing_keys = true
    local orig_sendEvent = UIManager.sendEvent
    UIManager.sendEvent = function(self, event)
        local h = type(event) == "table" and event.handler
        if h == "onKeyPress" or h == "onKeyRepeat" then
            local key = event.args and event.args[1]
            local name = type(key) == "table" and key.key
            local button = name and SHOULDER_KEYS[name]
            if button then
                -- Music button: never reaches KOReader. Holding it doesn't repeat.
                if h == "onKeyPress" then
                    local ok, err = pcall(Buttons.press, Buttons, button)
                    if not ok then logger.warn("Bitewing: button action failed:", err) end
                end
                return true
            end
            if (name == "LPgBack" or name == "LPgFwd") and Player:get("dpad_sideways", true) then
                local w = top_widget()
                if w and not is_reader_or_browser(w) and wants_sideways(w) then
                    event = Event:new(h == "onKeyPress" and "KeyPress" or "KeyRepeat",
                        Key:new(name == "LPgBack" and "Left" or "Right", key.modifiers or {}))
                end
            end
        end
        return orig_sendEvent(self, event)
    end
end

---------------------------------------------------------------------------
-- Plugin (one instance per reader / file browser)
---------------------------------------------------------------------------
local Bitewing = WidgetContainer:extend{
    name = "bitewing",
    is_doc_only = false,
}

function Bitewing:init()
    Buttons.plugin = self
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    if not Player:get("welcome_shown") then
        UIManager:scheduleIn(1, function()
            if Player:get("welcome_shown") then return end
            Player:set("welcome_shown", true)
            self:showHelp(true)
        end)
    end
end

function Bitewing:onCloseWidget()
    if Buttons.plugin == self then Buttons.plugin = nil end
end

function Bitewing:onDispatcherRegisterActions()
    Dispatcher:registerAction("bitewing_toggle",
        { category = "none", event = "BitewingToggle", title = _("Music: play / pause"), general = true })
    Dispatcher:registerAction("bitewing_next",
        { category = "none", event = "BitewingNext", title = _("Music: next song"), general = true })
    Dispatcher:registerAction("bitewing_prev",
        { category = "none", event = "BitewingPrev", title = _("Music: previous song"), general = true })
    Dispatcher:registerAction("bitewing_volup",
        { category = "none", event = "BitewingVolUp", title = _("Music: volume up"), general = true })
    Dispatcher:registerAction("bitewing_voldown",
        { category = "none", event = "BitewingVolDown", title = _("Music: volume down"), general = true })
    Dispatcher:registerAction("bitewing_nowplaying",
        { category = "none", event = "BitewingNowPlaying", title = _("Music: show music panel"), general = true, separator = true })
end

function Bitewing:onBitewingToggle() Buttons:run("toggle"); return true end
function Bitewing:onBitewingNext() Buttons:run("next"); return true end
function Bitewing:onBitewingPrev() Buttons:run("prev"); return true end
function Bitewing:onBitewingVolUp() Buttons:run("volup"); return true end
function Bitewing:onBitewingVolDown() Buttons:run("voldown"); return true end
function Bitewing:onBitewingNowPlaying() self:showNowPlaying(); return true end

-- Save the position when KOReader exits, restarts or the device sleeps.
-- (mpv itself is stopped by its watchdog as soon as KOReader's process ends.)
function Bitewing:onExit()
    Player:stop()
end
function Bitewing:onRestart()
    Player:stop()
end
function Bitewing:onSuspend()
    Player:saveState()
end

function Bitewing:showHelp(first_time)
    local lines = {}
    for _i, b in ipairs(SHOULDER_ORDER) do
        local a = ACTION_BY_ID[Player:shoulderAction(b)]
        if a and a.id ~= "none" then table.insert(lines, "• " .. b .. ": " .. a.label) end
    end
    local lid = ""
    if Player:lidOn() and Device:lidSupported() then
        lid = _("Close the lid while music plays: the screen turns off and the music keeps going. The shoulder buttons still work. With the lid closed, press L2 twice to lock them (twice again to unlock).") .. "\n\n"
    end
    UIManager:show(InfoMessage:new{
        text = (first_time and (_("Bitewing is ready.") .. "\n\n") or "")
            .. T(_("Put your albums in %1, one folder per album. Each album plays as a playlist."),
                Library.albumsRoot(Player:musicDir())) .. "\n\n"
            .. _("Shoulder buttons, anywhere in KOReader:") .. "\n"
            .. table.concat(lines, "\n") .. "\n\n"
            .. lid
            .. _("Everything else is in the Music tab of the top menu (Start button)."),
    })
end

---------------------------------------------------------------------------
-- Music tab
---------------------------------------------------------------------------
function Bitewing:addToMainMenu(menu_items)
    menu_items[TAB] = { icon = TAB_ICON, text = _("Music") }

    local function refresh(touchmenu_instance)
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end

    menu_items.bitewing_now = {
        text_func = function() return now_playing_short(Player:status()) end,
        callback = function() self:showNowPlaying() end,
    }
    menu_items.bitewing_toggle = {
        text_func = function()
            local st = Player:status()
            local label = (st and st.state == "playing") and _("Pause") or _("Play")
            return with_button(label, "toggle")
        end,
        keep_menu_open = true,
        callback = function(tm) Player:toggle(); refresh(tm) end,
    }
    menu_items.bitewing_next = {
        text_func = function() return with_button(_("Next song"), "next") end,
        keep_menu_open = true,
        callback = function(tm) Player:next(); refresh(tm) end,
    }
    menu_items.bitewing_prev = {
        text_func = function() return with_button(_("Previous song"), "prev") end,
        keep_menu_open = true,
        callback = function(tm) Player:prev(); refresh(tm) end,
    }
    menu_items.bitewing_volume = {
        text_func = function() return T(_("Volume: %1%"), Player:volume()) end,
        keep_menu_open = true,
        callback = function(tm)
            UIManager:show(SpinWidget:new{
                title_text = _("Music volume"),
                value = Player:volume(),
                value_min = 0,
                value_max = MAX_VOLUME,
                value_step = 5,
                value_hold_step = 20,
                unit = "%",
                default_value = 70,
                callback = function(spin)
                    Player:setVolume(spin.value)
                    refresh(tm)
                end,
            })
        end,
    }
    menu_items.bitewing_albums = {
        text = _("Albums"),
        callback = function() self:showAlbums() end,
    }
    menu_items.bitewing_browse = {
        text = _("Browse folders"),
        callback = function() self:showBrowser(Player:musicDir()) end,
    }
    menu_items.bitewing_playall = {
        text = _("Play all songs"),
        keep_menu_open = true,
        callback = function(tm) Player:playAll(false); refresh(tm) end,
    }
    menu_items.bitewing_shuffleall = {
        text = _("Shuffle all songs"),
        keep_menu_open = true,
        callback = function(tm) Player:playAll(true); refresh(tm) end,
    }
    menu_items.bitewing_queue = {
        text = _("Up next"),
        callback = function() self:showQueue() end,
    }
    menu_items.bitewing_shuffle = {
        text = _("Shuffle"),
        checked_func = function() return Player:shuffleOn() end,
        keep_menu_open = true,
        callback = function() Player:setShuffle(not Player:shuffleOn()) end,
    }
    menu_items.bitewing_repeat = {
        text_func = function() return T(_("Repeat: %1"), REPEAT_LABEL[Player:repeatMode()] or Player:repeatMode()) end,
        sub_item_table = {
            { text = REPEAT_LABEL.all, radio = true, checked_func = function() return Player:repeatMode() == "all" end,
              callback = function() Player:setRepeat("all") end },
            { text = REPEAT_LABEL.one, radio = true, checked_func = function() return Player:repeatMode() == "one" end,
              callback = function() Player:setRepeat("one") end },
            { text = REPEAT_LABEL.off, radio = true, checked_func = function() return Player:repeatMode() == "off" end,
              callback = function() Player:setRepeat("off") end },
        },
    }
    menu_items.bitewing_stop = {
        text = _("Stop music"),
        enabled_func = function() return Player:isRunning() end,
        keep_menu_open = true,
        callback = function(tm) Player:stop(); refresh(tm) end,
    }

    local function shoulder_menu(button)
        local sub = {}
        for _i, a in ipairs(ACTIONS) do
            table.insert(sub, {
                text = a.label,
                radio = true,
                checked_func = function() return Player:shoulderAction(button) == a.id end,
                callback = function() Player:setShoulderAction(button, a.id) end,
            })
        end
        return {
            text_func = function()
                local a = ACTION_BY_ID[Player:shoulderAction(button)]
                return T(_("%1: %2"), button, a and a.label or "")
            end,
            sub_item_table = sub,
        }
    end

    menu_items.bitewing_settings = {
        text = _("Music settings"),
        sub_item_table = {
            {
                text_func = function() return T(_("Music folder: %1"), Player:musicDir()) end,
                keep_menu_open = true,
                callback = function(tm) self:chooseMusicDir(tm) end,
            },
            {
                text = _("Resume where I left off"),
                checked_func = function() return Player:resumeOn() end,
                callback = function() Player:set("resume", not Player:resumeOn()) end,
                separator = true,
            },
            {
                text = _("Shoulder buttons"),
                sub_item_table = {
                    shoulder_menu("L1"),
                    shoulder_menu("R1"),
                    shoulder_menu("L2"),
                    shoulder_menu("R2"),
                    {
                        text = _("Reset to defaults"),
                        separator = true,
                        keep_menu_open = true,
                        callback = function(tm) Player:set("shoulder_map", nil); refresh(tm) end,
                    },
                },
            },
            {
                text = _("Keep playing when the lid is closed"),
                help_text = _("Closing the lid turns the screen off and the music keeps playing. With nothing playing, the lid does what the system normally does (usually suspend). Needs a lid, and Knulli, Batocera or a systemd system such as ROCKNIX."),
                enabled_func = function() return Device:lidSupported() end,
                checked_func = function() return Player:lidOn() end,
                callback = function()
                    local on = not Player:lidOn()
                    Player:set("lid_keeps_playing", on)
                    if Mpv:isRunning() then
                        if on and Device.has_lid then Device:takeLid(Mpv.koreader_pid) else Device:releaseLid() end
                    end
                end,
            },
            {
                text = _("Pause when headphones are unplugged"),
                checked_func = function() return Player:get("pause_on_unplug", true) end,
                callback = function() Player:set("pause_on_unplug", not Player:get("pause_on_unplug", true)) end,
                separator = true,
            },
            {
                text = _("Show song name when a button is pressed"),
                checked_func = function() return Player:get("popups", true) end,
                callback = function() Player:set("popups", not Player:get("popups", true)) end,
            },
            {
                text = _("D-pad left/right also moves between buttons"),
                help_text = _("With this on, the d-pad's left and right move between buttons in dialogs, menu tabs and the keyboard (the shoulder buttons used to do this). In books and lists they still turn pages."),
                checked_func = function() return Player:get("dpad_sideways", true) end,
                callback = function() Player:set("dpad_sideways", not Player:get("dpad_sideways", true)) end,
                separator = true,
            },
            {
                text = _("How to use Bitewing"),
                keep_menu_open = true,
                callback = function() self:showHelp(false) end,
            },
        },
    }
end

function Bitewing:chooseMusicDir(touchmenu_instance)
    -- Start in the music folder, or the nearest folder above it that exists.
    local start = Player:musicDir()
    while start ~= "/" and not Library.isDir(start) do start = Library.dirname(start) end
    UIManager:show(PathChooser:new{
        select_directory = true,
        select_file = false,
        show_files = false,
        path = start,
        onConfirm = function(path)
            Player:set("music_dir", path)
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    })
end

---------------------------------------------------------------------------
-- Music panel (a regular KOReader button dialog)
---------------------------------------------------------------------------
local function panel_text(st)
    local text = now_playing_long(st)
    local hints = {}
    for _i, b in ipairs(SHOULDER_ORDER) do
        local a = ACTION_BY_ID[Player:shoulderAction(b)]
        if a and a.short then table.insert(hints, b .. " " .. a.short) end
    end
    -- Two hints per line so they never wrap mid-hint.
    local lines = {}
    for i = 1, #hints, 2 do
        table.insert(lines, hints[i + 1] and (hints[i] .. "   ·   " .. hints[i + 1]) or hints[i])
    end
    if #lines > 0 then text = text .. "\n\n" .. table.concat(lines, "\n") end
    return text
end

function Bitewing:showNowPlaying(selected)
    local dialog
    local function reopen()
        if not is_shown(dialog) then return end
        local sel = dialog.selected and { x = dialog.selected.x, y = dialog.selected.y }
        UIManager:close(dialog)
        self:showNowPlaying(sel)
    end
    local function act(fn)
        return function()
            fn()
            -- Give mpv a moment to switch songs before redrawing.
            UIManager:scheduleIn(0.3, reopen)
        end
    end
    local function close() UIManager:close(dialog) end

    local st = Player:status()
    dialog = ButtonDialog:new{
        title = panel_text(st),
        title_align = "center",
        -- Start on Play/Pause so A works straight away.
        selected = selected or { x = 2, y = 1 },
        tap_close_callback = function() if Buttons.panel == dialog then Buttons.panel = nil end end,
        buttons = {
            {
                { text = _("Previous"), callback = act(function() Player:prev() end) },
                { text = (st and st.state == "playing") and _("Pause") or _("Play"),
                  callback = act(function() Player:toggle() end) },
                { text = _("Next"), callback = act(function() Player:next() end) },
            },
            {
                { text = _("Volume −"), callback = act(function() Player:changeVolume(-5) end) },
                { text = _("Volume +"), callback = act(function() Player:changeVolume(5) end) },
            },
            {
                { text = Player:shuffleOn() and _("Shuffle: on") or _("Shuffle: off"),
                  callback = act(function() Player:setShuffle(not Player:shuffleOn()) end) },
                { text = T(_("Repeat: %1"), REPEAT_LABEL[Player:repeatMode()] or ""),
                  callback = act(function() Player:setRepeat(REPEAT_NEXT[Player:repeatMode()] or "all") end) },
            },
            {
                { text = _("Up next"), callback = function() close(); self:showQueue() end },
                { text = _("Albums"), callback = function() close(); self:showAlbums() end },
                { text = _("Close"), callback = close },
            },
        },
    }
    -- KOReader's ButtonTable highlights its first button (Previous) while
    -- it's built, and the dialog then keeps a selection of its own that it
    -- doesn't draw: on a handheld, Previous stayed black and the real
    -- selection lost its highlight at each redraw. Clear that, and show the
    -- focus where the dialog really is.
    for _i, row in ipairs(dialog.layout or {}) do
        for _j, button in ipairs(row) do button:handleEvent(Event:new("Unfocus")) end
    end
    if dialog.selected then
        dialog:moveFocusTo(dialog.selected.x, dialog.selected.y, FocusManager.FORCED_FOCUS)
    end
    Buttons.panel = dialog
    Buttons.refresh_panel = function() UIManager:scheduleIn(0.3, reopen) end
    UIManager:show(dialog)

    -- Keep the time and song name current while the panel is open.
    local last = panel_text(st)
    local function tick()
        if not is_shown(dialog) then return end
        if panel_text(Player:status()) ~= last then
            reopen()
        else
            UIManager:scheduleIn(1, tick)
        end
    end
    UIManager:scheduleIn(1, tick)
end

---------------------------------------------------------------------------
-- Library browser: a regular KOReader list, like the file browser.
---------------------------------------------------------------------------
function Bitewing:folderTitle(dir)
    local root = Player:musicDir():gsub("/+$", "")
    if dir == root then return _("Music") end
    local rel = dir:sub(#root + 2)
    if dir:sub(1, #root + 1) ~= root .. "/" then rel = Library.basename(dir) end
    return _("Music") .. "/" .. rel
end

function Bitewing:buildFolderItems(menu, dir, is_album)
    local items = {}
    local dirs, tracks, playlists = Library.list(dir)
    if is_album == nil then is_album = Library.isAlbumDir(dir) end
    -- An album lists all its songs, including those in CD1/CD2 folders;
    -- other subfolders (artwork, scans) are left out.
    local full = {}
    if is_album then
        full = Library.albumTracks(dir)
        dirs = {}
    else
        for i, t in ipairs(tracks) do full[i] = dir .. "/" .. t end
    end
    -- "Play all" in a folder plays everything under it. Collecting that can
    -- mean reading every folder below, so it's done when it's pressed.
    local function play_list()
        local list = is_album and full or Library.scan(dir)
        if #list == 0 then
            Player:showError(T(_("No songs in:\n%1"), dir))
            return nil
        end
        return list
    end

    local function open_dir(path, n)
        return function()
            open_list(menu, n, self:folderTitle(path), self:buildFolderItems(menu, path))
        end
    end
    local function play_and_close(fn)
        return function()
            if fn() ~= false then UIManager:close(menu) end
        end
    end

    if #full > 0 or #dirs > 0 then
        table.insert(items, {
            text = is_album and _("Play album") or _("Play all"),
            bold = true,
            callback = play_and_close(function()
                local list = play_list()
                return list ~= nil and Player:playList(list, 1, { shuffle = false })
            end),
        })
        table.insert(items, {
            text = is_album and _("Shuffle album") or _("Shuffle all"),
            bold = true,
            callback = play_and_close(function()
                local list = play_list()
                return list ~= nil and Player:playList(list, 1, { shuffle = true, random_start = true })
            end),
        })
    end
    for _i, d in ipairs(dirs) do
        local path = dir .. "/" .. d
        local sub_dirs, sub_tracks, sub_playlists = Library.list(path)
        table.insert(items, {
            text = d .. "/",
            mandatory = tostring(#sub_dirs + #sub_tracks + #sub_playlists),
            callback = open_dir(path, #items + 1),
        })
    end
    for _i, pl in ipairs(playlists) do
        local path = dir .. "/" .. pl
        table.insert(items, {
            text = pl,
            mandatory = _("playlist"),
            callback = play_and_close(function() return Player:playPath(path) end),
        })
    end
    for i, path in ipairs(full) do
        table.insert(items, {
            text = is_album and string.format("%d. %s", i, Library.songName(path)) or Library.prettyName(path),
            mandatory = (path:match("%.([^./]+)$") or ""):lower(),
            -- Starts at this song; follows the Shuffle setting for the rest.
            callback = play_and_close(function() return Player:playList(full, i) end),
        })
    end
    if #items == 0 then
        table.insert(items, { text = _("No songs here"), select_enabled = false })
    end
    return items
end

---------------------------------------------------------------------------
-- Lists (Albums, folders, Up next): KOReader's Menu, set up for the D-pad.
---------------------------------------------------------------------------

-- Puts the D-pad focus on item n of the list on screen, and draws it.
-- KOReader only draws the focus by itself where there's no touch screen,
-- and the KOReader that PortMaster runs counts as having one (the mouse),
-- so the focus would stay hidden until a button is pressed.
local function focus_item(menu, n)
    local item = menu.item_table[n]
    if not item or type(menu.layout) ~= "table" then return end
    -- The layout also has the title bar's buttons in it: look the row up.
    for y, row in ipairs(menu.layout) do
        for x, w in ipairs(row) do
            if w.entry == item then
                menu:moveFocusTo(x, y, FocusManager.FORCED_FOCUS)
                return
            end
        end
    end
end

-- Shows `items` in the menu (with `title`, if given), on the page of item
-- n, with the focus on it.
local function show_items(menu, title, items, n)
    n = n or 1
    menu:switchItemTable(title, items, n)
    -- KOReader's Menu keeps the title it was made with in menu.title.
    if title then menu.bitewing_title = title end
    focus_item(menu, n)
end

-- Opens an album or folder (item n of the list on screen) in the same menu.
function open_list(menu, n, title, items)
    local parent = menu.item_table
    parent.bitewing_title = menu.bitewing_title
    parent.bitewing_opened = n
    table.insert(menu.item_table_stack, parent)
    show_items(menu, title, items, 1)
end

-- A full-screen list, shown. Fill it with show_items().
local function new_list(title)
    local menu = Menu:new{
        title = title,
        item_table = {},
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        single_line = true,
        is_enable_shortcut = false, -- like KOReader's file browser
        -- No line under every row, as in KOReader's table of contents. The
        -- D-pad's focus is a line under its row, and among grey lines under
        -- every row it can't be seen.
        line_color = Blitbuffer.COLOR_WHITE,
        -- And a thick one: the focus line is as thick as the row lines
        -- (1 pixel by default) in the KOReader that PortMaster ships, too thin
        -- to see on a handheld. The other rows' lines are white.
        linesize = Size.line.focus_indicator,
    }
    menu.bitewing_title = title
    -- Back from an album or folder: the list it was opened from, at the same
    -- row (KOReader's Menu goes back to the top of the list).
    function menu:onClose()
        local parent = table.remove(self.item_table_stack)
        if not parent then return self:onCloseAllMenus() end
        show_items(self, parent.bitewing_title, parent, parent.bitewing_opened)
        return true
    end
    UIManager:show(menu)
    return menu
end

function Bitewing:showBrowser(dir)
    Library.clearCache()
    if not Library.isDir(dir) then
        UIManager:show(InfoMessage:new{
            text = T(_("Music folder not found:\n%1\n\nCreate it and copy your songs there, or choose another folder in Music settings."), dir),
        })
        return
    end
    local menu = new_list(self:folderTitle(dir))
    show_items(menu, nil, self:buildFolderItems(menu, dir))
end

---------------------------------------------------------------------------
-- Albums: every folder with songs in it (under <music>/Albums if there is
-- one). Picking one opens its songs; "Play album" plays it as a playlist.
---------------------------------------------------------------------------
function Bitewing:showAlbums()
    Library.clearCache()
    local music = Player:musicDir()
    if not Library.isDir(music) then return self:showBrowser(music) end
    local root = Library.albumsRoot(music)
    local albums = Library.albums(root)
    if #albums == 0 and root ~= music then
        -- An empty Albums folder: look through the whole music folder instead.
        root = music
        albums = Library.albums(root)
    end
    if #albums == 0 and Library.isAlbumDir(root) then
        -- The music folder is one album (its songs, no album folders).
        albums = { { path = root, name = Library.basename(root), count = #Library.albumTracks(root) } }
    end
    local menu = new_list(T(_("Albums (%1)"), #albums))
    local items = {}
    for i, a in ipairs(albums) do
        table.insert(items, {
            text = a.name,
            mandatory = T(a.count == 1 and _("%1 song") or _("%1 songs"), a.count),
            callback = function()
                open_list(menu, i, a.name, self:buildFolderItems(menu, a.path, true))
            end,
        })
    end
    if #items == 0 then
        table.insert(items, { text = T(_("No albums in %1"), root), select_enabled = false })
    end
    show_items(menu, nil, items)
end

---------------------------------------------------------------------------
-- Up next
---------------------------------------------------------------------------
function Bitewing:showQueue()
    local p = Player:isRunning() and Mpv:getProperties({ "playlist" })
    local list = p and p.playlist
    if type(list) ~= "table" or #list == 0 then
        UIManager:show(InfoMessage:new{ text = _("Nothing queued yet. Pick an album, or use Play all songs."), timeout = 3 })
        return
    end
    local menu = new_list(T(_("Up next (%1 songs)"), #list))
    local items = {}
    local current = 1
    for i, e in ipairs(list) do
        local name = Library.songName(e.filename or "")
        if Library.isGenericName(e.filename or "") and e.title and e.title ~= "" then name = e.title end
        local is_current = e.current or e.playing
        if is_current then current = i end
        table.insert(items, {
            text = string.format("%d. %s", i, name),
            bold = is_current and true or nil,
            mandatory = is_current and _("now playing") or nil,
            callback = function()
                Mpv:command("playlist-play-index", i - 1)
                Mpv:command("set_property", "pause", false)
                UIManager:close(menu)
            end,
        })
    end
    show_items(menu, nil, items, current)
end

Bitewing.Player = Player -- for the tests

return Bitewing
