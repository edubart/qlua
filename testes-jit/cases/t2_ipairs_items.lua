-- tier 2: ipairs with the table in a register loads the item with the step: of each type, of
-- another type later, from the hash part, and from '__index' after the last one.
-- decide: entries 1189; deopts 44;
local function ints (t) local s = 0; for i, x in ipairs(t) do s = s + x * i end return s end
local function floats (t) local s = 0.5; for _, x in ipairs(t) do s = s + x end return s end
local function tables (t) local s = 0; for _, x in ipairs(t) do s = s + x.v end return s end
local function any (t) local s = 0; for i, x in ipairs(t) do if x then s = s + i end end return s end
local function list (n, f) local t = {}; for i = 1, n do t[i] = f(i) end return t end
local kinds = {
  {ints, function (i) return i end},
  {floats, function (i) return i + 0.25 end},
  {tables, function (i) return {v = i} end},
  {any, function (i) return i % 3 == 0 and "x" or i % 3 == 1 end},
}
for _, k in ipairs(kinds) do
  local f, new = k[1], k[2]
  local t = list(20, new)
  local s
  for i = 1, 300 do s = f(t) end
  local function try (what, ...) print(what, select(2, pcall(f, t))); s = f(list(20, new)) end
  print(s, f({}))
  t[21], t[22] = new(21), nil; try("longer")
  t = setmetatable(list(20, new), {__index = function (_, i) return i < 24 and new(i) or nil end})
  try("index")
  t = setmetatable(list(20, new), {}); try("no index")
  t = {[1] = new(1), [2] = new(2), [3] = new(3)}; try("hash part")
  for j, v in ipairs{7, 7.5, "8", {v = 9}, true, false} do
    t = list(20, new); t[13] = v; try("other " .. j)
  end
  t = list(20, new); t[9] = nil; try("hole")
end
