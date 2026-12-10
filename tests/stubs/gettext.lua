return setmetatable({ ngettext = function(a, b, n) return n == 1 and a or b end }, { __call = function(_, s) return s end })
