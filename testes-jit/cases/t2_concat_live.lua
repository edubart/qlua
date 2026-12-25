-- '__concat' inlined: its frame begins in the caller's, whose slots there are dead
local A, B = {x = 1}, {x = 2}
local function get (v) return type(v) == "table" and v.x or #tostring(v) end
local function mix (a, b, c) return a + b * c end
local function run (n, o)
  local t, s = A, 0
  setmetatable(o, {__concat = function () t = (t == A) and B or A return "" end})
  for i = 1, n do
    s = (s + get(o .. "x")) % 1003
    s = (s + mix(i, 2, mix(i, s, mix(1, t.x, mix(t.x, 2, i))))) % 1003
  end
  return s
end
for r = 1, 3 do print(run(300, {x = r})) end
