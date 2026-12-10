local W = { kind = "pathchooser" }
function W:new(o) o = o or {}; self.__index = self; return setmetatable(o, self) end
return W
