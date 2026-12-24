-- a builtin compiled in memory (ljit_r_tr.c, 'memop'): it may write the two
-- slots above its arguments, so a value a register has for one is stored first
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
collectgarbage("stop")
local D = setmetatable({}, {__add = function()
  local s = {}
  for i = 1, 250 do
    local n, v = debug.getlocal(2, i)
    if n == nil then break end
    if type(v) == "number" and (n ~= "(temporary)" or STRIPPED) then s[#s + 1] = i .. "=" .. v end
  end
  print(table.concat(s, " "))
  return 0 end})
local k1, k2 = 2.5, 3
local function leaf(x, y) return k1 - k2 end
local vals = {9, 2.25, "4", 16, 0.25}
local function f(N, D)
  local s, u = 0.0, 0.0
  for i = 1, N do
    local a = vals[i % 5 + 1]
    u = leaf(i, i, 3)
    s = s + (i + math.sqrt(a))
  end
  local _ = D + 0
  return s, u
end
for i = 1, 12 do print(f(i, D)) end
