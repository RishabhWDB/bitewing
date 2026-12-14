-- Like KOReader's ButtonDialog on a handheld without a touchscreen (as
-- PortMaster's KOReader is): its ButtonTable focuses, and draws, its first
-- button while it's built; the dialog then keeps a `selected` of its own
-- (default 1,1) that it doesn't draw. moveFocusTo is a d-pad move (drawn).
local W = { kind = "buttondialog" }

local function button(spec)
    local b = { text = spec.text, callback = spec.callback, focused = false }
    function b:handleEvent(ev)
        if ev.handler == "onFocus" then self.focused = true
        elseif ev.handler == "onUnfocus" then self.focused = false end
        return true
    end
    return b
end

function W:new(o)
    o = o or {}
    self.__index = self
    setmetatable(o, self)
    o.layout = {}
    for i, row in ipairs(o.buttons or {}) do
        o.layout[i] = {}
        for j, spec in ipairs(row) do o.layout[i][j] = button(spec) end
    end
    if o.layout[1] and o.layout[1][1] then o.layout[1][1].focused = true end
    o.selected = o.selected and { x = o.selected.x, y = o.selected.y } or { x = 1, y = 1 }
    return o
end

function W:moveFocusTo(x, y)
    local current = self.layout[self.selected.y] and self.layout[self.selected.y][self.selected.x]
    local target = self.layout[y] and self.layout[y][x]
    if not target then return false end
    if current and current ~= target then current:handleEvent({ handler = "onUnfocus" }) end
    self.selected = { x = x, y = y }
    target:handleEvent({ handler = "onFocus" })
    return true
end

--- The texts of the buttons drawn as focused (for the tests).
function W:highlighted()
    local t = {}
    for _y, row in ipairs(self.layout) do
        for _x, b in ipairs(row) do if b.focused then table.insert(t, b.text) end end
    end
    return table.concat(t, ",")
end

return W
