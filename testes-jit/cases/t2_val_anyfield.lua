-- fields of tables with many layouts: there, by __index, absent, of several types
local C = {}; C.__index = C; C.deflt = 7
local function mk(i)
  local t = setmetatable({id = i}, C)
  if i % 2 == 0 then t.left = mk(i // 2) end
  if i % 3 == 0 then t.right = {id = i, up = i} end
  if i % 5 == 0 then t.w = i % 10 == 0 and 1.5 or 2 end
  return t
end
local ns = {}
for i = 1, 30 do ns[i] = mk(i) end
local function f(n)
  local s = 0
  for i = 1, n do
    local t = ns[i % 30 + 1]
    if t.left then s = s + t.left.id end
    if t.right and t.right.up > 3 then s = s + 1 end
    if t.w then s = s + t.w end
    s = s + t.deflt
  end
  return s
end
for i = 1, 6 do print(f(1000 + i)) end
-- '__index' that is a function, or leads in a circle
local calls = 0
local F = setmetatable({}, {__index = function (t, k) calls = calls + 1; return k == "left" and 5 or nil end})
local far = {left = 9}
for i = 1, 20 do far = setmetatable({}, {__index = far}) end
local function get (t) return t.left end
local all = {{left = 1}, {a = 1, left = 2}, {b = 1, c = 2, left = 2.5}, F, far, {x = 1}, {left = {}}, {left = "s"}}
for r = 1, 40 do
  local n = 0
  for i = 1, #all do
    local v = get(all[i])
    if math.type(v) then n = n + v elseif v then n = n + 100 end
  end
  if r % 10 == 0 then print(r, n, calls) end
end
local A, B = {}, {}
setmetatable(A, {__index = B}); setmetatable(B, {__index = A})
print(pcall(get, A)); print(pcall(get, 3))
-- a function that another one replaces at each call
local function map (t, f) local r = 0; for i = 1, #t do r = r + f(t[i]) end; return r end
local fs = {}
for i = 1, 9 do fs[i] = load("return function (x) return x + " .. i .. " end")() end
local s = 0
for i = 1, 90 do s = s + map({1, 2, 3}, fs[i % 9 + 1]) end
print(s)
