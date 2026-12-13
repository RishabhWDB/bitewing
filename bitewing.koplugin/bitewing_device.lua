--[[
Hardware glue for Bitewing: the lid, the headphone jack and auto-sleep.

  * Lid (hall sensor). Knulli reports it as KEY_INSERT (closed) and
    KEY_DELETE (opened), mainline kernels as SW_LID. The system normally
    suspends on lid close, which would stop the music, so while Bitewing's
    player runs it takes the lid over: screen off while music plays, the
    system's own action otherwise.
      - Knulli / Batocera: the system.lid setting is set to "none" and put
        back when the player stops or KOReader exits (or by mpv-launch.sh
        if KOReader crashes).
      - systemd systems (ROCKNIX, ...): a systemd-inhibit lock on the lid
        switch, which ends by itself with KOReader; logind's
        HandleLidSwitch* settings say what to do otherwise.
      - Anything else: the lid is left to the system.
    With an HDMI screen plugged in, closing the lid only turns the built-in
    screen off, as Knulli and logind do.
  * Headphone jack. The kernel reports plugging/unplugging as
    SW_HEADPHONE_INSERT; Bitewing pauses when headphones are pulled out, so
    the music doesn't suddenly play out loud from the speaker.
  * Auto-sleep. Knulli's battery saver mutes the sound after 5 minutes
    without a button press (and suspends 15 minutes later); a ".pause" file
    tells it to wait. On systemd an "idle" inhibitor lock does the same.
    Bitewing holds them while music is playing.

Everything here is best-effort: where the commands and devices aren't
there, nothing happens.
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

-- Input devices are opened with the C library's own open(). PortMaster runs
-- KOReader with libcrusty.so preloaded, whose open() refuses /dev/input/*
-- (CRUSTY_BLOCK_INPUT=1) so that KOReader doesn't read the gamepad itself,
-- and that kept Bitewing from seeing the lid and the headphone jack. Bitewing
-- only listens to those two (it never grabs a device).
local function libc_open()
    local musl = ({ arm64 = "aarch64", x64 = "x86_64" })[jit.arch]
    for _i, name in ipairs({ "libc.so.6", musl and ("libc.musl-" .. musl .. ".so.1") }) do
        local ok, lib = pcall(ffi.load, name)
        if ok then
            local found, fn = pcall(function() return lib.open end)
            if found and fn then return fn, lib end
        end
    end
    return C.open
end
local sys_open, libc = libc_open()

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
            local fd = sys_open(path, bit.bor(O_RDONLY, O_NONBLOCK, O_CLOEXEC))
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
-- Who handles the lid and sleep on this system:
--   "knulli"  Knulli / Batocera: system.lid setting, battery saver, brightness
--   "systemd" ROCKNIX and other systemd systems: logind, via systemd-inhibit
--   false     anything else: the lid is left alone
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

local function is_dir(path) return lfs.attributes(path, "mode") == "directory" end

Device.systemd_dir = "/run/systemd/system"
Device.logind_conf = "/etc/systemd/logind.conf"
Device.backlight_dir = "/sys/class/backlight"
Device.backlight_save = "/tmp/bitewing-backlight"
-- Knulli's lid-control reads the H700's HDMI state here.
Device.hdmi_state_file = "/sys/devices/platform/soc/6000000.hdmi/extcon/hdmi/state"
Device.drm_dir = "/sys/class/drm"
Device.power_dir = "/sys/class/power_supply"

function Device:has(name)
    self._has = self._has or {}
    if self._has[name] == nil then self._has[name] = self.hasCommand(name) end
    return self._has[name]
end

function Device:backend()
    if self._backend == nil then
        if is_dir(self.lid_save:match("^(.*)/[^/]*$") or "/") and self:has("batocera-settings-set") then
            self._backend = "knulli"
        elseif is_dir(self.systemd_dir) and self:has("systemd-inhibit") then
            self._backend = "systemd"
        else
            self._backend = false
        end
    end
    return self._backend
end

function Device:canControlLid()
    return self:backend() ~= false
end

--- Can Bitewing keep the music going with the lid shut here? Needs a lid
--- sensor and a system whose lid handling it knows (see backend()).
function Device:lidSupported()
    if not self:canControlLid() then return false end
    if self.fds then return self.has_lid end -- already watching
    if self.lid_probed == nil then
        pcall(function() self:open() end)
        self.lid_probed = self.has_lid
        self:closeAll()
    end
    return self.lid_probed
end

local function first_line(path)
    local text = read_file(path)
    return text and text:match("[^\n]*"):match("^%s*(.-)%s*$")
end

--- Is an external screen (HDMI / DisplayPort) plugged in? With one, closing
--- the lid only turns the built-in screen off: Knulli does that, and
--- logind's HandleLidSwitchDocked is "ignore" by default.
function Device:docked()
    local state = read_file(self.hdmi_state_file)
    if state then return not state:match("HDMI=0") end
    local ok, iter, st = pcall(lfs.dir, self.drm_dir)
    if not ok then return false end
    for name in iter, st do
        if (name:match("%-HDMI%-") or name:match("%-DP%-")) and first_line(self.drm_dir .. "/" .. name .. "/status") == "connected" then
            return true
        end
    end
    return false
end

-- Charging from a wall plug or USB (logind's HandleLidSwitchExternalPower).
function Device:onExternalPower()
    local ok, iter, st = pcall(lfs.dir, self.power_dir)
    if not ok then return false end
    for name in iter, st do
        local dir = self.power_dir .. "/" .. name
        local kind = first_line(dir .. "/type")
        if (kind == "Mains" or kind == "USB") and first_line(dir .. "/online") == "1" then return true end
    end
    return false
end

-- logind's lid settings: the main file, then drop-ins in file-name order
-- (the last value wins). For the same file name, /etc beats /run beats
-- /usr/lib, as in systemd. (ROCKNIX links /etc/systemd/logind.conf.d to
-- /storage/.config/logind.conf.d, where its device quirks write.)
function Device:logindDropinDirs()
    return self.logind_dropin_dirs or {
        "/usr/lib/systemd/logind.conf.d",
        "/usr/local/lib/systemd/logind.conf.d",
        "/run/systemd/logind.conf.d",
        self.logind_conf .. ".d",
    }
end

function Device:logindSettings()
    local files = { self.logind_conf }
    local by_name = {}
    for _i, dir in ipairs(self:logindDropinDirs()) do
        local ok, iter, state = pcall(lfs.dir, dir)
        if ok then
            for name in iter, state do
                if name:match("%.conf$") then by_name[name] = dir .. "/" .. name end
            end
        end
    end
    local names = {}
    for name in pairs(by_name) do table.insert(names, name) end
    table.sort(names)
    for _i, name in ipairs(names) do table.insert(files, by_name[name]) end
    local values = {}
    for _i, f in ipairs(files) do
        for line in (read_file(f) or ""):gmatch("[^\n]+") do
            local k, v = line:match("^%s*(HandleLidSwitch%a*)%s*=%s*(%S+)")
            if k then values[k] = v end
        end
    end
    return values
end

function Device:logindLidMode(docked)
    local conf = self:logindSettings()
    local value
    if docked then
        value = conf.HandleLidSwitchDocked or "ignore"
    elseif conf.HandleLidSwitchExternalPower and self:onExternalPower() then
        value = conf.HandleLidSwitchExternalPower
    else
        value = conf.HandleLidSwitch or "suspend"
    end
    if value == "ignore" or value == "lock" then return "none" end
    if value == "poweroff" or value == "halt" then return "shutdown" end
    return "suspend"
end

--- What the system would do on lid close (before Bitewing took the lid):
--- "suspend", "shutdown", "dispoff" (screen off + mute), "screenoff" (just
--- the built-in screen, when docked) or "none".
function Device:originalLidMode()
    local docked = self:docked()
    if self:backend() == "systemd" then return self:logindLidMode(docked) end
    if docked then return "screenoff" end -- Knulli's lid-control, with HDMI
    local saved = read_file(self.lid_save)
    local mode = saved and saved:match("^(%S+)")
    if mode and LID_MODES[mode] then return mode end
    return "suspend"
end

-- Holds a systemd inhibitor lock for as long as KOReader runs (or until we
-- kill it). Returns its pid.
function Device:inhibit(what, why, pid)
    local cmd = string.format(
        "systemd-inhibit --what=%s --who=Bitewing --why='%s' --mode=block"
        .. " sh -c 'while kill -0 %d 2>/dev/null; do sleep 2; done' >/dev/null 2>&1 & echo $!",
        what, why, tonumber(pid) or 0)
    return tonumber(self.capture(cmd))
end

function Device:uninhibit(ipid)
    if ipid then self.sh(string.format("pkill -P %d 2>/dev/null; kill %d 2>/dev/null", ipid, ipid)) end
end

--- Takes over the lid while music can play.
function Device:takeLid(pid)
    local backend = self:backend()
    if not backend then return false end
    if backend == "systemd" then
        if not self.lid_inhibit then
            self.lid_inhibit = self:inhibit("handle-lid-switch", "Music keeps playing with the lid closed", pid)
        end
        self.lid_taken = self.lid_inhibit ~= nil
        return self.lid_taken
    end
    -- Knulli: remember the user's setting, then switch the lid action off.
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

--- Gives the lid back to the system.
function Device:releaseLid()
    if self.lid_inhibit then
        self:uninhibit(self.lid_inhibit)
        self.lid_inhibit = nil
        self.lid_taken = false
        return true
    end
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
-- Without Knulli's batocera-brightness: the first backlight in sysfs, with
-- its brightness saved so it can be put back.
function Device:sysfsScreen(on)
    local bl = string.format("b=$(ls -d %s/* 2>/dev/null | head -n1); [ -n \"$b\" ] && ", self.backlight_dir)
    local save = self.backlight_save
    if on then
        return bl .. string.format("[ -f %s ] && cat %s > \"$b/brightness\" && rm -f %s", save, save, save)
    end
    return bl .. string.format("{ [ -f %s ] || cat \"$b/brightness\" > %s; echo 0 > \"$b/brightness\"; }", save, save)
end

function Device:screenCommand(on)
    if self:has("batocera-brightness") then
        return "batocera-brightness " .. (on and "dispon" or "dispoff")
    end
    return self:sysfsScreen(on)
end

function Device:screenOff()
    self.sh("(" .. self:screenCommand(false) .. ") >/dev/null 2>&1 &")
end

function Device:screenOn()
    self.sh("(" .. self:screenCommand(true) .. ") >/dev/null 2>&1 &")
end

Device.mute_flag = "/tmp/bitewing-muted" -- so mpv-launch.sh can unmute after a crash

function Device:muteSystem(on)
    if not self:has("batocera-audio") then return end
    if on then write_file(self.mute_flag, "bitewing\n") else os.remove(self.mute_flag) end
    self.sh("batocera-audio setSystemVolume " .. (on and "mute" or "unmute") .. " >/dev/null 2>&1 &")
end

--- Suspends in the background. With `screen_back_on`, the screen is turned
--- back on around the sleep, so a missed lid-open event can't leave it dark.
function Device:suspend(screen_back_on)
    if self:backend() == "systemd" then
        -- systemctl returns at once, so put the screen back first: it is off
        -- while the device sleeps anyway.
        local before = screen_back_on and (self:screenCommand(true) .. "; ") or ""
        self.sh("(" .. before .. "systemctl suspend) >/dev/null 2>&1 &")
        return
    end
    local after = screen_back_on and "; batocera-brightness dispon" or ""
    self.sh("(pm-is-supported --suspend && pm-suspend" .. after .. ") >/dev/null 2>&1 &")
end

function Device:shutdown()
    if self:backend() == "systemd" then
        self.sh("systemctl poweroff >/dev/null 2>&1 &")
    else
        self.sh("knulli-shutdown -s >/dev/null 2>&1 &")
    end
end

--- Keeps the system from muting or sleeping for being idle while music
--- plays: Knulli's battery saver waits while a .pause file exists; systemd
--- gets an "idle" inhibitor.
function Device:keepAwake(on, pid)
    on = on and true or false
    if self.awake == on then return end
    self.awake = on
    if on then
        local dir = self.pause_file:match("^(.*)/[^/]*$")
        if dir and is_dir(dir) then
            write_file(self.pause_file, "bitewing\n")
        end
        if self:backend() == "systemd" and not self.idle_inhibit then
            self.idle_inhibit = self:inhibit("idle", "Playing music", pid or self.koreader_pid)
        end
    else
        os.remove(self.pause_file)
        if self.idle_inhibit then
            self:uninhibit(self.idle_inhibit)
            self.idle_inhibit = nil
        end
    end
end

-- Seconds on a clock that only goes forward (for telling a double press).
pcall(ffi.cdef, "struct timespec { long tv_sec; long tv_nsec; };")
pcall(ffi.cdef, "int clock_gettime(int, struct timespec *);")
local CLOCK_MONOTONIC = 1
function Device.now()
    local ok, t = pcall(function()
        local ts = ffi.new("struct timespec")
        if C.clock_gettime(CLOCK_MONOTONIC, ts) ~= 0 then return nil end
        return tonumber(ts.tv_sec) + tonumber(ts.tv_nsec) / 1e9
    end)
    return ok and t or os.time()
end

Device._libc = libc -- keeps the C library loaded, for sys_open

return Device
