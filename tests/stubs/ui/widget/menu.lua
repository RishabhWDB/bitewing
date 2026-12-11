-- Behaves like KOReader's Menu where Bitewing relies on it:
-- - menu.title stays the title it was made with (switchItemTable only shows
--   the new one: shown_title here);
-- - the focus layout has the title bar's close button as its top row, then
--   the rows of the page on screen;
-- - the focus starts on the first row of the page and isn't drawn
--   (focused_entry stays nil) unless moveFocusTo is called;
-- - Back goes to the parent list, at the top.
local M = { kind = "menu", perpage = 10 }
function M:new(o)
    o = o or {}; self.__index = self; setmetatable(o, self)
    o.item_table_stack = {}; o.item_table = o.item_table or {}
    o.shown_title = o.title; o.page = 1
    o:updateItems(1)
    return o
end
function M:getPageNumber(n)
    if #self.item_table == 0 or n == 0 then return 1 end
    return math.ceil(math.min(n, #self.item_table) / self.perpage)
end
function M:updateItems(select_number)
    self.layout = { { { is_close_button = true } } }
    local first = (self.page - 1) * self.perpage
    for i = first + 1, math.min(first + self.perpage, #self.item_table) do
        table.insert(self.layout, { { entry = self.item_table[i] } })
    end
    self.selected = { x = 1, y = 1 + (select_number or 1) }
    self.focused_entry = nil
end
function M:switchItemTable(title, items, n)
    if title then self.shown_title = title end
    if items then self.item_table = items end
    if n == nil then self.page = 1 elseif n >= 0 then self.page = self:getPageNumber(n) end
    self:updateItems(1)
end
function M:moveFocusTo(x, y, flags)
    local w = self.layout[y] and self.layout[y][x]
    if not w then return false end
    self.selected = { x = x, y = y }
    self.focused_entry = w.entry
    self.focus_flags = flags
    return true
end
function M:onClose()
    if #self.item_table_stack == 0 then return self:onCloseAllMenus() end
    local p = table.remove(self.item_table_stack)
    self:switchItemTable(p.title, p)
    return true
end
function M:onCloseAllMenus() self.closed = true; return true end
return M
