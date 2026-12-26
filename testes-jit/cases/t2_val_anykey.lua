-- tables with strings and objects as keys: there or not, new ones, of several types
local function count (words)
  local n = {}
  for i = 1, #words do local w = words[i]; n[w] = (n[w] or 0) + 1 end
  return n
end
local words = {}
for w in ("the cat and the dog and the bird or a cat or no bird at all but the end"):gmatch("%a+") do
  words[#words + 1] = w
end
for turn = 1, 12 do
  local n = count(words)
  print(turn, n.the, n["and"], n.cat, n.bird, n.zebra, n["end"])
  if turn > 6 then words[#words + 1] = "w" .. turn; words[#words + 1] = ("long"):rep(20) .. turn % 2 end
end
-- objects as keys; values of several types; a value taken away
local objs = {}
for i = 1, 9 do objs[i] = i % 3 == 0 and function () return i end or {id = i} end
local function mark (n)
  local seen, order, s = {}, {}, 0
  for i = 1, n do
    local o = objs[i * i % 9 + 1]
    if seen[o] then s = s + seen[o]; if i % 4 == 0 then seen[o] = nil end
    else seen[o] = i; order[#order + 1] = i end
  end
  return s, #order
end
for i = 1, 8 do print(mark(90 + i)) end
local function mixed (keys, t, n)
  local s = ""
  for i = 1, n do
    local k = keys[i % #keys + 1]
    local v = t[k]
    if v == nil then t[k] = i elseif i % 7 == 0 then t[k] = "s" .. i
    elseif i % 11 == 0 then t[k] = i / 2 elseif i % 13 == 0 then t[k] = {} end
    if i % 29 == 0 then s = s .. type(v) .. (math.type(v) or "") end
  end
  return s
end
for i = 1, 6 do print(mixed({"a", "b", objs[1], "c", objs[3], print, "d"}, {}, 300 + i)) end
-- fields that are read by name, too, while the table grows by other keys
local function both (keys)
  local t, s = {x = 1, y = 2}, 0
  for i = 1, #keys do
    s = s + t.x; t[keys[i]] = i; t.x = t.x + 1; s = s + t.y + t.x
    if i % 5 == 0 then t[keys[i - 1]] = nil end
  end
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return s, t.x, t.y, n
end
local keys = {}
for i = 1, 60 do keys[i] = "k" .. i * 7 % 41 end
keys[30] = "x"; keys[50] = "y"
for i = 1, 6 do print(both(keys)) end
-- __index and __newindex, a class whose method is replaced by way of a variable
local log = 0
local base = {left = 1, right = 2}
local kinds = {setmetatable({}, {__index = base}), setmetatable({up = 5}, {__index = function (t, k) log = log + 1; return 3 end}),
  setmetatable({}, {__newindex = function (t, k, v) log = log + 10; rawset(t, k, v) end})}
local names = {"left", "right", "up", "down"}
local function walk (t, n)
  local s = 0
  for i = 1, n do local k = names[i % 4 + 1]; s = s + (t[k] or 0); if i % 9 == 0 then t[k] = i end end
  return s
end
for i = 1, 24 do print(walk(kinds[i % 3 + 1], 40), log); if i % 6 == 0 then for _, k in ipairs(names) do kinds[i // 6 % 3 + 1][k] = nil end end end
local C = {}; C.__index = C
function C.get () return 1 end
function C.set () return 2 end
local obj, s = setmetatable({}, C), 0
local function change (k, f) C[k] = f end
for i = 1, 200 do
  s = s + obj:get() + obj:set()
  if i % 40 == 0 then local j = i; change(i % 80 == 0 and "get" or "set", function () return j end) end
end
print(s)
-- objects that only a table with other keys holds, through collections
local keep = {}
for turn = 1, 5 do
  for i = 1, 60 do local k = words[i % #words + 1]; keep[k] = {i}; if i % 20 == 0 then collectgarbage("step") end end
  local n = 0
  for _, w in ipairs(words) do n = n + keep[w][1] end
  print(n)
end
print(pcall(function (t, k) for i = 1, 9 do t[k] = i end end, nil, "x"))
-- a new object in a table that the collector has been through already
local function put (t, ks, n)
  for i = 1, n do local k = ks[i]; t[k] = {k}; if i % 6 == 0 then t[k] = i end end
end
local old, weak = {}, setmetatable({}, {__mode = "v"})
local ks = {"p", "q", "r", old}
for i = 1, 50 do put(old, ks, 4); old[ks[i % 4 + 1]] = i % 3 == 0 and i or nil end
put(old, ks, 4)
local lost = 0
collectgarbage("incremental")
local ballast = {}
for i = 1, 3000 do ballast[i] = {i} end
for turn = 1, 60 do
  collectgarbage()
  for i = 1, turn % 30 do collectgarbage("step", 8) end
  put(old, ks, 1); weak[1] = old.p
  collectgarbage()
  if weak[1] ~= old.p then lost = lost + 1 end
end
print(lost)
collectgarbage("generational")
for turn = 1, 20 do
  collectgarbage("step"); collectgarbage("step"); collectgarbage("step")
  put(old, ks, 1); weak[1] = old.p
  collectgarbage("step")
  if weak[1] ~= old.p then lost = lost + 1 end
end
print(lost)
