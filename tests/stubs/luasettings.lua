local LS = {}
function LS:open(path) local o = { path = path, data = {} }; return setmetatable(o, { __index = LS }) end
function LS:readSetting(k, default) local v = self.data[k]; if v == nil then return default end; return v end
function LS:saveSetting(k, v) self.data[k] = v; return self end
function LS:delSetting(k) self.data[k] = nil; return self end
function LS:flush() self.flushed = (self.flushed or 0) + 1 end
return LS
