local M = { kind = "menu" }
function M:new(o) o = o or {}; self.__index = self; setmetatable(o, self); o.item_table_stack = {}; o.item_table = o.item_table or {}; return o end
function M:switchItemTable(title, items, n) if title then self.title = title end; if items then self.item_table = items end; self.selected_n = n end
function M:onClose() if #self.item_table_stack == 0 then self.closed = true else local p = table.remove(self.item_table_stack); self:switchItemTable(p.title, p) end end
return M
