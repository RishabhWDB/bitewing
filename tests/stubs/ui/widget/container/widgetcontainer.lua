local W = {}
function W:extend(o) o = o or {}; self.__index = self; return setmetatable(o, self) end
function W:new(o) o = o or {}; self.__index = self; setmetatable(o, self); if o.init then o:init() end; return o end
return W
