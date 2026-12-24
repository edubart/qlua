-- an exit to the 'return' of an inlined function makes its frame and those of
-- its callers, whose functions have to be in their slots by then
local G = {m = 2.5, k = 7}
local o = setmetatable({1.5}, {__index = function (t, k)
  return k == 'n' and 1 or G[k]
end})
local function me (s) return s.m end
local function two (s) local v = me(s); return v end
local t = {}
for i = 1, 3000 do t[1] = me(o) end
print(t[1])
for i = 1, 3000 do t[1] = two(o); if i == 2000 then G.m = "x" end end
print(t[1])
for i = 1, 3000 do t[1] = me(o); if i % 1000 == 0 then G.m = i end end
print(t[1])
