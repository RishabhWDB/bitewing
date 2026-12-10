--[[
RG34XXSP / Knulli hardware glue for Bitewing:

  * Lid (hall sensor). Knulli reports it as KEY_INSERT (closed) and KEY_DELETE
    (opened) and normally suspends the device, which would stop the music.
    While Bitewing's player is running we set Knulli's lid action to "none"
    and handle the lid ourselves: screen off while music plays, Knulli's own
    action (suspend by default) otherwise. The original setting is restored
    when the player stops or KOReader exits (or by mpv-launch.sh if KOReader
    crashes).
  * Headphone jack. The kernel reports plugging/unplugging as
    SW_HEADPHONE_INSERT; Bitewing pauses when headphones are pulled out, so
    the music doesn't suddenly play out loud from the speaker.
  * Knulli's battery saver mutes the sound after 5 minutes without a button
    press (and suspends 15 minutes later). A ".pause" file tells it to wait;
    Bitewing keeps one while music is playing.

Everything here is best-effort: on other systems the commands and devices
simply aren't there and nothing happens.
]]

local ffi = require("ffi")
local bit = require("bit")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

pcall(ffi.cdef, "int open(const char *, int, ...);")
pcall(ffi.cdef, "ssize_t read(int, void *, size_t);")
pcall(ffi.cdef, "int close(int);")
pcall(ffi.cdef, "int ioctl(int, unsigned long, ...);")
pcall(ffi.cdef, [[
struct bitewing_input_event {
    long tv_sec;
    long tv_usec;
    unsigned short type;
    unsigned short code;
    int value;
};
]])

local C = ffi.C

local O_RDONLY = 0
local O_NONBLOCK = 2048     -- 04000
local O_CLOEXEC = 524288    -- 02000000

local EV_KEY, EV_SW = 0x01, 0x05
local KEY_A, KEY_INSERT, KEY_DELETE = 30, 110, 111
local SW_LID, SW_HEADPHONE_INSERT = 0x00, 0x02

local EVENT_SIZE = ffi.sizeof("struct bitewing_input_event")
local BATCH = 64

-- _IOC(_IOC_READ, 'E', nr, len). Plain arithmetic: bit.* would give a
-- negative 32-bit number, which is the wrong request as an unsigned long.
local function eviocg(nr, len)
    return 2 * 2^30 + len * 2^16 + 0x45 * 2^8 + nr
end

local function test_bit(buf, n)
    local byte = buf[math.floor(n / 8)]
    return bit.band(byte, bit.lshift(1, n % 8)) ~= 0
end

local Device = {
    input_dir = "/dev/input",
    pause_file = "/var/run/battery-saver/bitewing.pause",
    lid_save = "/userdata/system/.bitewing-lid",
    accept_unknown = false, -- tests: also read devices that can't be queried
    fds = nil,
    has_lid = false,   -- found the lid sensor
    lid_taken = false, -- Knulli's lid action is switched off by us
    awake = false,     -- battery saver is paused by us
}

--- Runs a shell command without PortMaster's library overrides.
--- (Overridden by the tests.)
function Device.sh(cmd)
    return os.execute("unset LD_PRELOAD LD_LIBRARY_PATH; " .. cmd)
end

function Device.capture(cmd)
    local p = io.popen("unset LD_PRELOAD LD_LIBRARY_PATH; " .. cmd .. " 2>/dev/null")
    if not p then return "" end
    local out = p:read("*a") or ""
    p:close()
    return (out:gsub("%s+$", ""))
end

function Device.hasCommand(name)
    return Device.capture("command -v " .. name) ~= ""
end

---------------------------------------------------------------------------
-- Input devices (lid + headphone jack)
---------------------------------------------------------------------------

-- Is this input device the lid sensor or the headphone jack? (Not a keyboard
-- or gamepad: those would just flood us with events.)
local function interesting(fd)
    local keys = ffi.new("uint8_t[96]")
    local sws = ffi.new("uint8_t[4]")
    local got_keys = C.ioctl(fd, eviocg(0x20 + EV_KEY, 96), keys) >= 0
    local got_sws = C.ioctl(fd, eviocg(0x20 + EV_SW, 4), sws) >= 0
    if not got_keys and not got_sws then return nil end -- not an evdev device
    local lid = (got_sws and test_bit(sws, SW_LID))
        or (got_keys and test_bit(keys, KEY_INSERT) and not test_bit(keys, KEY_A))
    local jack = got_sws and test_bit(sws, SW_HEADPHONE_INSERT)
    if lid or jack then return true, lid end
    return false
end

function Device:open()
    self:closeAll()
    self.fds = {}
    self.has_lid = false
    local ok, iter, state = pcall(lfs.dir, self.input_dir)
    if not ok then return 0 end
    for name in iter, state do
        if name:match("^event%d+$") then
            local path = self.input_dir .. "/" .. name
            local fd = C.open(path, bit.bor(O_RDONLY, O_NONBLOCK, O_CLOEXEC))
            if fd >= 0 then
                local want, lid = interesting(fd)
                if want == nil then want, lid = self.accept_unknown, self.accept_unknown end
                if lid then self.has_lid = true end
                if want then
                    table.insert(self.fds, fd)
                    logger.dbg("Bitewing: watching", path)
                else
                    C.close(fd)
                end
            end
        end
    end
    return #self.fds
end

function Device:closeAll()
    for _i, fd in ipairs(self.fds or {}) do C.close(fd) end
    self.fds = nil
end

local event_buf = ffi.new("struct bitewing_input_event[?]", BATCH)

--- Reads whatever happened since the last call. Returns a list of
--- "lid_close", "lid_open", "hp_out", "hp_in".
function Device:poll()
    if not self.fds then self:open() end
    local out = {}
    for _i, fd in ipairs(self.fds) do
        for _round = 1, 8 do
            local n = tonumber(C.read(fd, event_buf, EVENT_SIZE * BATCH))
            if not n or n < EVENT_SIZE then break end
            for i = 0, math.floor(n / EVENT_SIZE) - 1 do
                local e = event_buf[i]
                local t, c, v = e.type, e.code, e.value
                if t == EV_KEY and v == 1 and c == KEY_INSERT then
                    table.insert(out, "lid_close")
                elseif t == EV_KEY and v == 1 and c == KEY_DELETE then
                    table.insert(out, "lid_open")
                elseif t == EV_SW and c == SW_LID then
                    table.insert(out, v ~= 0 and "lid_close" or "lid_open")
                elseif t == EV_SW and c == SW_HEADPHONE_INSERT then
                    table.insert(out, v ~= 0 and "hp_in" or "hp_out")
                end
            end
            if n < EVENT_SIZE * BATCH then break end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Knulli's lid setting
---------------------------------------------------------------------------
local LID_MODES = { suspend = true, shutdown = true, dispoff = true, none = true }

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function write_file(path, text)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(text)
    f:close()
    return true
end

function Device:canControlLid()
    if self.lid_supported == nil then
        self.lid_supported = lfs.attributes(self.lid_save:match("^(.*)/[^/]*$") or "/", "mode") == "directory"
            and self.hasCommand("batocera-settings-set")
    end
    return self.lid_supported
end

--- What Knulli would do on lid close (before Bitewing changed it).
function Device:originalLidMode()
    local saved = read_file(self.lid_save)
    local mode = saved and saved:match("^(%S+)")
    if mode and LID_MODES[mode] then return mode end
    return "suspend"
end

--- Takes over the lid while music can play. Remembers Knulli's setting.
function Device:takeLid(pid)
    if not self:canControlLid() then return false end
    local mode
    local saved = read_file(self.lid_save)
    if saved then
        mode = saved:match("^(%S+)") -- left over from a crash: keep the real original
    end
    if not mode or not LID_MODES[mode] then
        mode = self.capture("batocera-settings-get system.lid")
        if not LID_MODES[mode] then mode = "suspend" end
    end
    write_file(self.lid_save, mode .. " " .. tostring(pid or 0) .. "\n")
    self.sh("batocera-settings-set system.lid none >/dev/null 2>&1")
    self.lid_taken = true
    return true
end

--- Gives the lid back to Knulli.
function Device:releaseLid()
    local saved = read_file(self.lid_save)
    if not saved then self.lid_taken = false; return false end
    local mode = saved:match("^(%S+)")
    if mode and LID_MODES[mode] then
        self.sh("batocera-settings-set system.lid " .. mode .. " >/dev/null 2>&1")
    end
    os.remove(self.lid_save)
    self.lid_taken = false
    return true
end

---------------------------------------------------------------------------
-- Screen, sound, suspend
---------------------------------------------------------------------------
function Device:screenOff()
    self.sh("batocera-brightness dispoff >/dev/null 2>&1 &")
end

function Device:screenOn()
    self.sh("batocera-brightness dispon >/dev/null 2>&1 &")
end

function Device:muteSystem(on)
    self.sh("batocera-audio setSystemVolume " .. (on and "mute" or "unmute") .. " >/dev/null 2>&1 &")
end

--- Suspends in the background. With `screen_back_on`, the screen is turned
--- back on after waking, so a missed lid-open event can't leave it dark.
function Device:suspend(screen_back_on)
    local after = screen_back_on and "; batocera-brightness dispon" or ""
    self.sh("(pm-is-supported --suspend && pm-suspend" .. after .. ") >/dev/null 2>&1 &")
end

function Device:shutdown()
    self.sh("knulli-shutdown -s >/dev/null 2>&1 &")
end

--- Keeps Knulli's battery saver from muting/suspending while music plays.
function Device:keepAwake(on)
    on = on and true or false
    if self.awake == on then return end
    self.awake = on
    if on then
        local dir = self.pause_file:match("^(.*)/[^/]*$")
        if dir and lfs.attributes(dir, "mode") == "directory" then
            write_file(self.pause_file, "bitewing\n")
        end
    else
        os.remove(self.pause_file)
    end
end

return Device
