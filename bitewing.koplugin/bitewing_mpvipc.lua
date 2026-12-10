--[[
Minimal mpv JSON-IPC client for KOReader (LuaJIT FFI, no extra libraries).

Starts mpv as an audio-only background process through mpv-launch.sh and talks
to it over a Unix socket. The launcher also watches KOReader's PID, so mpv is
killed even if KOReader crashes.
]]

local ffi = require("ffi")
local json = require("json")
local logger = require("logger")

local C = ffi.C

-- Declare each symbol on its own: if KOReader already declared it, the
-- redefinition error is swallowed and the existing declaration is used.
local function cdef(s) pcall(ffi.cdef, s) end
cdef("int socket(int domain, int type, int protocol);")
cdef("int connect(int sockfd, const void *addr, unsigned int addrlen);")
cdef("long send(int sockfd, const void *buf, unsigned long len, int flags);")
cdef("long read(int fd, void *buf, unsigned long count);")
cdef("int close(int fd);")
cdef("int getpid(void);")
cdef("struct pollfd { int fd; short events; short revents; };")
cdef("int poll(struct pollfd *fds, unsigned long nfds, int timeout);")
cdef("struct bitewing_sockaddr_un { unsigned short sun_family; char sun_path[108]; };")

local AF_UNIX, SOCK_STREAM = 1, 1
local POLLIN = 1
local MSG_NOSIGNAL = 0x4000 -- never let a dead mpv SIGPIPE-kill KOReader

local MpvIPC = {
    socket_path = "/tmp/bitewing.sock",
    log_path = "/tmp/bitewing.log",
}

local function shell_quote(s)
    return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end
MpvIPC.shell_quote = shell_quote

local function connect(path)
    local fd = C.socket(AF_UNIX, SOCK_STREAM, 0)
    if fd < 0 then return nil end
    local addr = ffi.new("struct bitewing_sockaddr_un")
    addr.sun_family = AF_UNIX
    ffi.copy(addr.sun_path, path)
    -- KOReader may already declare connect() with `const struct sockaddr *`:
    -- cast to that when the type exists, otherwise pass our struct as is.
    local ok, sa = pcall(ffi.cast, "const struct sockaddr *", addr)
    if not ok then sa = addr end
    if C.connect(fd, sa, ffi.sizeof(addr)) ~= 0 then
        C.close(fd)
        return nil
    end
    return fd
end

function MpvIPC:isRunning()
    local fd = connect(self.socket_path)
    if fd then
        C.close(fd)
        return true
    end
    return false
end

MpvIPC.koreader_pid = C.getpid()

--- Waits `ms` milliseconds (poll() with no descriptors: portable).
function MpvIPC.sleep(ms)
    C.poll(ffi.new("struct pollfd[1]"), 0, ms)
end

--- Starts mpv if it is not already running. Returns true, or nil and an error.
function MpvIPC:start(plugin_dir, volume)
    if self:isRunning() then return true end
    local cmd = string.format("sh %s %d %s %d %s >/dev/null 2>&1 &",
        shell_quote(plugin_dir .. "/mpv-launch.sh"),
        self.koreader_pid,
        shell_quote(self.socket_path),
        math.floor(volume or 70),
        shell_quote(self.log_path))
    os.execute(cmd)
    -- Wait up to ~5 s for the socket to accept connections.
    for _ = 1, 50 do
        if self:isRunning() then return true end
        MpvIPC.sleep(100)
    end
    local reason = "mpv did not start"
    local f = io.open(self.log_path, "r")
    if f then
        local log = f:read("*a") or ""
        f:close()
        if log:find("MPV_NOT_FOUND", 1, true) then
            reason = "mpv was not found on this system"
        elseif log ~= "" then
            reason = reason .. ":\n" .. log:sub(-300)
        end
    end
    logger.warn("Bitewing:", reason)
    return nil, reason
end

--- Sends several commands at once and returns their replies, indexed like
--- `commands`. Each reply is the decoded mpv message ({error=, data=}).
--- Returns nil if mpv is not reachable.
function MpvIPC:request(commands, timeout_ms)
    local fd = connect(self.socket_path)
    if not fd then return nil end
    local lines = {}
    for i, c in ipairs(commands) do
        lines[i] = json.encode({ command = c, request_id = i })
    end
    local payload = table.concat(lines, "\n") .. "\n"
    local sent = tonumber(C.send(fd, payload, #payload, MSG_NOSIGNAL))
    if sent ~= #payload then
        C.close(fd)
        return nil
    end

    local results = {}
    local remaining = #commands
    local buf = ""
    local rbuf = ffi.new("char[?]", 65536)
    local pfd = ffi.new("struct pollfd[1]")
    pfd[0].fd = fd
    pfd[0].events = POLLIN
    local budget = timeout_ms or 1500
    while remaining > 0 and budget > 0 do
        local r = C.poll(pfd, 1, 100)
        if r < 0 then break end
        if r == 0 then
            budget = budget - 100
        else
            local n = tonumber(C.read(fd, rbuf, 65536))
            if not n or n <= 0 then break end
            buf = buf .. ffi.string(rbuf, n)
            while true do
                local nl = buf:find("\n", 1, true)
                if not nl then break end
                local line = buf:sub(1, nl - 1)
                buf = buf:sub(nl + 1)
                local ok, msg = pcall(json.decode, line)
                -- Events are broadcast to every client; only take replies.
                if ok and type(msg) == "table" and msg.event == nil then
                    local id = tonumber(msg.request_id)
                    if id and commands[id] and results[id] == nil then
                        results[id] = msg
                        remaining = remaining - 1
                    end
                end
            end
        end
    end
    C.close(fd)
    return results
end

--- Runs one command. Returns data on success, or nil and the mpv error.
function MpvIPC:command(...)
    local res = self:request({ { ... } })
    if not res then return nil, "not running" end
    local r = res[1]
    if not r then return nil, "timeout" end
    if r.error ~= "success" then return nil, r.error end
    return r.data == nil and true or r.data
end

--- Fetches several properties at once. Missing ones are left nil.
function MpvIPC:getProperties(names)
    local cmds = {}
    for i, name in ipairs(names) do cmds[i] = { "get_property", name } end
    local res = self:request(cmds)
    if not res then return nil end
    local out = {}
    for i, name in ipairs(names) do
        local r = res[i]
        -- KOReader's JSON decoder may turn `null` into a sentinel: drop it.
        local t = r and type(r.data)
        if r and r.error == "success" and (t == "table" or t == "string" or t == "number" or t == "boolean") then
            out[name] = r.data
        end
    end
    return out
end

--- Stops mpv and waits (up to 2 s) until it is gone, so that playing
--- again straight away starts a new mpv instead of talking to this one.
function MpvIPC:quit()
    if not self:isRunning() then return end
    self:request({ { "quit" } }, 300)
    for _ = 1, 40 do
        if not self:isRunning() then return end
        MpvIPC.sleep(50)
    end
end

return MpvIPC
