local D = { screen = { getWidth = function() return 720 end, getHeight = function() return 480 end, scaleBySize = function(_, x) return x end } }
return setmetatable(D, { __index = function() return function() return false end end })
