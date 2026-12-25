-- a metamethod that is expected in its slot where it still lies from the turn
-- before (without debug information; of interest to the self-check)
local function f (a, b, n)
  local s = 0
  for i = 1, n do
    s = s + a.x + b.y
    a.x = i; b.y = s
  end
  return s
end
f = load(string.dump(f, true))
local log = 0
local mt = {__index = function (t, k) return k == "x" and 1 or 2 end,
            __newindex = function (t, k, v) log = log + v end}
local a, b = setmetatable({}, mt), setmetatable({}, mt)
for r = 1, 6 do print(f(a, b, 200), log) end
