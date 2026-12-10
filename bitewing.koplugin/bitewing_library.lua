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

-- Folders where most songs start with a number: there a leading number is
-- a track number even without a separator ("7 Intro.mp3"). Cached; the
-- browser clears the cache whenever it opens.
local numbered_cache = {}
function Library.clearCache() numbered_cache = {} end

local function folder_is_numbered(dir)
    local v = numbered_cache[dir]
    if v == nil then
        local _d, tracks = Library.list(dir)
        local n = 0
        for _, t in ipairs(tracks) do
            if t:match("^%d") then n = n + 1 end
        end
        v = #tracks >= 2 and n >= #tracks * 0.75
        numbered_cache[dir] = v
    end
    return v
end

--- Song name from a file's path, without its track number:
---   "01 Song.mp3", "01 - Song.mp3", "1. Song.mp3", "1-03 Song.flac" -> "Song".
--- A number that is part of the title stays ("99 Luftballons.mp3"), unless
--- the folder's songs are numbered that way ("7 Intro.mp3" next to
--- "8 Outro.mp3").
function Library.songName(path)
    local name = Library.prettyName(path)
    local stripped = name:gsub("^%d+%-%d+%s*[%.%-_]%s*", "")             -- "1-03 - Song"
    if stripped == name then stripped = name:gsub("^%d+%-%d+%s+", "") end -- "1-03 Song"
    if stripped == name then stripped = name:gsub("^%d+%s*[%.%-_]%s*", "") end -- "01 - Song", "1. Song"
    if stripped == name and (name:match("^0%d") or folder_is_numbered(Library.dirname(path))) then
        stripped = name:gsub("^%d+%s+", "")                               -- "01 Song", "7 Song"
    end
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

-- "Track 2" sorts before "Track 10". Each number becomes its length (3
-- digits) then its digits, compared as text: any length sorts by size
-- (dates, long IDs) and nothing overflows.
local function natural_key(s)
    return (s:lower():gsub("%d+", function(d)
        d = d:gsub("^0+", "")
        return string.format("%03d", #d) .. d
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

-- While a whole-library walk runs (Library.albums), each folder is read
-- once: deciding what is an album looks at the same folders several times.
local list_memo

--- Lists one folder: subfolders, tracks and playlists (each naturally sorted).
--- (Don't change the returned tables: they may be shared.)
function Library.list(dir)
    if list_memo and list_memo[dir] then
        local m = list_memo[dir]
        return m[1], m[2], m[3]
    end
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
    if list_memo then list_memo[dir] = { dirs, tracks, playlists } end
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

--- "CD1", "CD 2", "Disc 1", "Disk 02 - Live": one part of a multi-disc album.
function Library.isDiscFolder(name)
    local n = name:lower()
    return n:match("^cd%s*%d+") ~= nil or n:match("^dis[ck]%s*%d+") ~= nil
end

local function has_tracks(dir)
    local _d, tracks = Library.list(dir)
    return #tracks > 0
end

--- An album split into disc folders: it has CD1/CD2/... folders, and no
--- other subfolder with songs in it (artwork or scans folders are fine).
function Library.isMultiDisc(dir)
    local dirs = Library.list(dir)
    local discs = 0
    for _, d in ipairs(dirs) do
        if Library.isDiscFolder(d) then
            discs = discs + 1
        elseif has_tracks(dir .. "/" .. d) then
            return false
        end
    end
    return discs > 0
end

--- Is this folder one album? It has songs (its own or on discs) and no
--- other subfolders with songs.
function Library.isAlbumDir(dir)
    local dirs, tracks = Library.list(dir)
    if Library.isMultiDisc(dir) then return true end
    if #tracks == 0 then return false end
    for _, d in ipairs(dirs) do
        if has_tracks(dir .. "/" .. d) then return false end
    end
    return true
end

--- An album's songs in order: its own, then each disc's (CD1, CD2, ...).
function Library.albumTracks(dir)
    local dirs, tracks = Library.list(dir)
    local out = {}
    for _, t in ipairs(tracks) do table.insert(out, dir .. "/" .. t) end
    if Library.isMultiDisc(dir) then
        for _, d in ipairs(dirs) do
            if Library.isDiscFolder(d) then
                local _dd, disc_tracks = Library.list(dir .. "/" .. d)
                for _, t in ipairs(disc_tracks) do table.insert(out, dir .. "/" .. d .. "/" .. t) end
            end
        end
    end
    return out
end

--- Every folder under `root` that has songs in it, as an album:
--- { path=, name=, count= }. Nested folders ("Artist/Album") are named
--- "Artist / Album". Sorted by name.
function Library.albums(root)
    local out = {}
    local function walk(dir, rel, depth)
        if depth > 8 then return end
        if rel and Library.isMultiDisc(dir) then
            -- CD1, CD2, ... are one album.
            local all = Library.albumTracks(dir)
            if #all > 0 then table.insert(out, { path = dir, name = rel, count = #all }) end
            return
        end
        local dirs, tracks = Library.list(dir)
        if rel and #tracks > 0 then
            table.insert(out, { path = dir, name = rel, count = #tracks })
        end
        for _, d in ipairs(dirs) do
            walk(dir .. "/" .. d, rel and (rel .. " / " .. d) or d, depth + 1)
        end
    end
    local outer = list_memo
    list_memo = outer or {}
    local ok, err = pcall(walk, root, nil, 0)
    list_memo = outer
    if not ok then error(err) end
    table.sort(out, function(a, b) return Library.naturalLess(a.name, b.name) end)
    return out
end

--- Album name for a song, from its folder. nil when the song isn't in an
--- album folder (loose in the music or Albums folder).
function Library.albumName(path, music_dir)
    local dir = Library.dirname(path)
    local root = (music_dir or ""):gsub("/+$", "")
    if Library.isDiscFolder(Library.basename(dir)) then
        dir = Library.dirname(dir) -- "Album/CD2/song.mp3" belongs to "Album"
    end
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
