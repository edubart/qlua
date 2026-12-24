local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
local grow = setmetatable({}, {__index = function(t, k) return deep(3000) + k end,
                               __add = function(a, b) return deep(3000) end,
                               __call = function(self, ...) deep(3000); return select("#", ...) end,
                               __concat = function() deep(3000); return "c" end})
case("stack.realloc_in_ops", function(i)
  local a, b, c = i, i * 2, i * 3
  local r1 = grow[1]; local r2 = grow + a; local r3 = grow(a, b, c); local r4 = "x" .. grow .. "y"
  return a + b + c, r1, r2, r3, r4
end)
