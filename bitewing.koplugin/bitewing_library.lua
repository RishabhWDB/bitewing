--[[
Music library helpers: list folders/tracks, read playlists, natural sorting.
]]

local lfs = require("libs/libkoreader-lfs")

local Library = {}

Library.AUDIO_EXTS = {
    mp3 = true, flac = true, ogg = true, oga = true, opus = true, m4a = true,
    m4b = true, aac = true, wav = true, wma = true, ape = true, wv = true,
    mpc = true, aif = true, aiff = true, alac = true, mka = true, dsf = true,
    mod = true, xm = true, s3m = true, it = true,
}
Library.PLAYLIST_EXTS = { m3u = true, m3u8 = true, pls = true }

local function ext_of(name)
    local e = name:match("%.([^./]+)$")
    return e and e:lower() or ""
end

function Library.isAudio(name) return Library.AUDIO_EXTS[ext_of(name)] == true end
function Library.isPlaylist(name) return Library.PLAYLIST_EXTS[ext_of(name)] == true end

function Library.basename(path)
    return (path:gsub("/+$", ""):match("([^/]+)$")) or path
end

function Library.dirname(path)
    local d = path:gsub("/+$", ""):match("^(.*)/[^/]*$")
    if d == nil or d == "" then return "/" end
    return d
end

--- File name without its extension ("01 Song.mp3" -> "01 Song").
function Library.prettyName(path)
    local name = Library.basename(path):gsub("%.[^.]+$", "")
    return name
end

--- Song name from a file name, without a leading track number
--- ("01 - Song.mp3" -> "Song", "1-03 Song.flac" -> "Song").
function Library.songName(path)
    local name = Library.prettyName(path)
    local stripped = name:gsub("^%d+%-%d+%s*[%.%-_]?%s*", "") -- disc-track
    if stripped == name then stripped = name:gsub("^%d+%s*[%.%-_]?%s*", "") end
    if stripped ~= "" and stripped ~= name then return stripped end
    return name
end

--- True when a file name says nothing about the song ("Track 03",
--- "01", "AudioTrack 7", "Unknown"), so the song's tags should be used.
function Library.isGenericName(path)
    local n = Library.songName(path):lower():gsub("[%s%p]+", " "):gsub("^ ", ""):gsub(" $", "")
    return n == ""
        or n:match("^%d+$") ~= nil
        or n:match("^track ?%d*$") ~= nil
        or n:match("^audio ?track ?%d*$") ~= nil
        or n:match("^unknown") ~= nil
        or n:match("^untitled") ~= nil
end

-- "Track 2" sorts before "Track 10". Numbers are padded as text, so even
-- very long digit runs (dates, IDs) sort correctly and never overflow.
local function natural_key(s)
    return (s:lower():gsub("%d+", function(d)
        d = d:gsub("^0+", "")
        if #d < 20 then d = string.rep("0", 20 - #d) .. d end
        return d
    end))
end

function Library.naturalLess(a, b)
    local ka, kb = natural_key(a), natural_key(b)
    if ka == kb then return a < b end
    return ka < kb
end

local function is_dir(path) return lfs.attributes(path, "mode") == "directory" end
function Library.isDir(path) return is_dir(path) end
function Library.exists(path) return lfs.attributes(path, "mode") ~= nil end

--- Lists one folder: subfolders, tracks and playlists (each naturally sorted).
function Library.list(dir)
    local dirs, tracks, playlists = {}, {}, {}
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok then return dirs, tracks, playlists end
    for name in iter, state do
        if name:sub(1, 1) ~= "." then
            local full = dir .. "/" .. name
            local mode = lfs.attributes(full, "mode")
            if mode == "directory" then
                table.insert(dirs, name)
            elseif mode == "file" then
                if Library.isAudio(name) then
                    table.insert(tracks, name)
                elseif Library.isPlaylist(name) then
                    table.insert(playlists, name)
                end
            end
        end
    end
    table.sort(dirs, Library.naturalLess)
    table.sort(tracks, Library.naturalLess)
    table.sort(playlists, Library.naturalLess)
    return dirs, tracks, playlists
end

--- A subfolder of `dir` whose name matches `name`, ignoring case
--- ("Albums", "albums", "ALBUMS").
function Library.findChild(dir, name)
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok then return nil end
    name = name:lower()
    for entry in iter, state do
        if entry:lower() == name and is_dir(dir .. "/" .. entry) then
            return dir .. "/" .. entry
        end
    end
    return nil
end

--- Where the albums live: <music>/Albums if there is one, else <music>.
function Library.albumsRoot(music_dir)
    return Library.findChild(music_dir, "albums") or music_dir
end

--- Every folder under `root` that has songs in it, as an album:
--- { path=, name=, count= }. Nested folders ("Artist/Album") are named
--- "Artist / Album". Sorted by name.
function Library.albums(root)
    local out = {}
    local function walk(dir, rel, depth)
        if depth > 8 then return end
        local dirs, tracks = Library.list(dir)
        if rel and #tracks > 0 then
            table.insert(out, { path = dir, name = rel, count = #tracks })
        end
        for _, d in ipairs(dirs) do
            walk(dir .. "/" .. d, rel and (rel .. " / " .. d) or d, depth + 1)
        end
    end
    walk(root, nil, 0)
    table.sort(out, function(a, b) return Library.naturalLess(a.name, b.name) end)
    return out
end

--- Album name for a song, from its folder. nil when the song isn't in an
--- album folder (loose in the music or Albums folder).
function Library.albumName(path, music_dir)
    local dir = Library.dirname(path)
    local root = (music_dir or ""):gsub("/+$", "")
    if dir == root or dir == Library.albumsRoot(root) then return nil end
    if dir == "/" or dir == "" then return nil end
    return Library.basename(dir)
end

--- All tracks under a folder (its own tracks first, then each subfolder).
function Library.scan(dir, out, depth)
    out = out or {}
    depth = depth or 0
    if depth > 12 then return out end
    local dirs, tracks = Library.list(dir)
    for _, t in ipairs(tracks) do table.insert(out, dir .. "/" .. t) end
    for _, d in ipairs(dirs) do Library.scan(dir .. "/" .. d, out, depth + 1) end
    return out
end

--- Reads an .m3u/.m3u8/.pls playlist into a list of existing file paths.
function Library.readPlaylist(path)
    local out = {}
    local f = io.open(path, "r")
    if not f then return out end
    local base = Library.dirname(path)
    local pls = ext_of(path) == "pls"
    local first = true
    for line in f:lines() do
        if first then
            line = line:gsub("^\239\187\191", "") -- UTF-8 BOM (Windows editors)
            first = false
        end
        line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
        local entry
        if pls then
            entry = line:match("^[Ff]ile%d+=(.+)$")
        elseif line ~= "" and line:sub(1, 1) ~= "#" then
            entry = line
        end
        if entry then
            entry = entry:gsub("\\", "/")
            if entry:sub(1, 1) ~= "/" then entry = base .. "/" .. entry end
            if lfs.attributes(entry, "mode") == "file" then
                table.insert(out, entry)
            end
        end
    end
    f:close()
    return out
end

return Library
