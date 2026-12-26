-- '==' of a number that may be nil and one that is not, on either side; and of values of
-- any type in no order
local vals = {}
for i = 1, 60 do vals[i] = i * 7 % 5 end
local floats = {}
for i = 1, 60 do floats[i] = i * 7 % 5 + 0.5 end
local function get (t, i) if i < 1 or i > 60 then return nil end return t[i] end
local function run (t, from, by)
  local c, n = get(t, from), 0
  if not c then return 0 end
  while get(t, from) == c do n = n + 1; from = from + by end
  return n
end
local function count (t, c)
  local n, m = 0, 0
  for i = -5, 66 do
    if c == get(t, i) then n = n + 1 end
    if get(t, i) ~= c then m = m + i end
  end
  return n, m
end
for _ = 1, 8 do
  local s = 0
  for i = -2, 62 do s = s + run(vals, i, 5) * 3 + run(floats, i, -5) end
  print(s, count(vals, 2), count(floats, 2.5), count(vals, 2.0), count(floats, 9))
end

local big = 1 << 53
local str = ("x"):rep(50)
local mixed = {1, 1.0, 1.5, 0/0, "1", "x", str, ("x"):rep(49) .. "x", false, true, {}, print, big, big + 1,
  big + 0.0, 0, -0.0, function () end, setmetatable({}, {__eq = function () return true end})}
mixed[#mixed + 1] = mixed[11]
local function pairsof (list, n)
  local same = {}
  for i = 0, n * n - 1 do
    local a, b = list[i * 13 % n + 1], list[i // n + 1]
    same[i + 1] = a == b and "1" or "0"
  end
  return table.concat(same)
end
local r = pairsof(mixed, #mixed + 1)  -- (one is nil)
for _ = 1, 30 do assert(pairsof(mixed, #mixed + 1) == r) end
print(r)
