local U = { _window_stack = {}, tasks = {} }
function U:show(w) table.insert(self._window_stack, { widget = w }) end
function U:close(w)
    for i = #self._window_stack, 1, -1 do if self._window_stack[i].widget == w then table.remove(self._window_stack, i) end end
    w.closed = true
end
function U:scheduleIn(t, f) table.insert(self.tasks, { t = t, f = f }) end
function U:setDirty() end
-- Simplified KOReader routing: toasts never stop propagation, the top non-toast widget gets it.
function U:sendEvent(event)
    -- Like KOReader: toasts close on any input and never stop the event.
    for i = #self._window_stack, 1, -1 do
        local w = self._window_stack[i].widget
        if w.toast and (event.handler == "onKeyPress" or event.handler == "onKeyRepeat") then table.remove(self._window_stack, i) end
    end
    for i = #self._window_stack, 1, -1 do
        local w = self._window_stack[i].widget
        if not w.toast then
            if w[event.handler] then return w[event.handler](w, unpack(event.args, 1, event.args.n)) end
            return
        end
    end
end
function U.last()
    local s = U._window_stack
    return s[#s] and s[#s].widget
end
function U.runTasks(max_t)
    local now = U.tasks; U.tasks = {}
    for _, x in ipairs(now) do if not max_t or x.t <= max_t then x.f() else table.insert(U.tasks, x) end end
end
return U
