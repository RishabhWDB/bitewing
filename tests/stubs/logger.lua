-- Minimal stand-in for KOReader's logger. Hides KOReader's own "menu id not
-- found" noise (our stub menus don't contain KOReader's built-in entries).
local function log(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    local line = table.concat(parts, " ")
    if not line:match("^menu id not found") then io.stderr:write("[log] ", line, "\n") end
end
return { warn = log, info = log, dbg = function() end, err = log }
