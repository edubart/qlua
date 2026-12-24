-- Fields of tables of several layouts at one place: two are looked for where
-- they were last found; a third one, no such field, no value or another type
-- there is for tier 1.
local function mk (x, ...)
  local t = {}
  for _, k in ipairs {...} do t[k] = 0 end
  t.x = x; t.y = x * 2; t.next = {x = x + 1}; t.s = "s" .. x
  return t
end
local A = mk(1.5)
local B = mk(2.5, "a", "b", "c", "d", "e")
local C = mk(3.5, "a", "b", "c", "d", "e", "f", "g", "h", "i", "j")
local function sum (n, ...)
  local s, q = 0.0, 0
  local ts = {...}
  for i = 1, n do
    local t = ts[i % #ts + 1]
    s = s + t.x * 0.5 - t.y
    q = q + t.next.x
    t.x = t.x + 1; t.y = s
    if t.s == "s2.5" then q = q + 1 end
  end
  return s, q
end
local function run (what, ...)
  for _ = 1, 60 do pcall(sum, 9, ...) end
  local r = table.pack(pcall(sum, 9, ...))
  print(what, r[1], r[2], r[3])
end
run("two", A, B)
run("three", A, B, C)
run("two others", B, C)
B.x = 7; run("an integer", A, B)
B.x = nil; run("no value", A, B)
B.x = 1.5; run("a value again", A, B)
B.x = "3"; run("a string", A, B)
B.x = 1.5
local D = setmetatable({y = 1.0}, {__index = B})
run("from its class", A, D)
A.next = nil; run("no table", A, B)
A.next = {x = 1.0}
debug.setmetatable(1, {__index = A, __newindex = function () end})
run("a number", A, 5, B)
debug.setmetatable(1, nil)

-- a value of any type that is gone: from the class, and '__newindex'
local log = 0
local mt = {__index = {s = "class"}, __newindex = function (t, k, v) log = log + 1 end}
local function any (n, t, u, gone)
  local r, x = nil, 0.5
  for i = 1, n do
    if i == gone then t.s = nil end
    r = t.s; t.s = i % 2 == 0 and "a" or "b"
    x = x * 0.5 + i
    t, u = u, t
  end
  return r, x
end
local function two () return setmetatable(mk(1.5), mt), setmetatable(mk(2.5, "a", "b", "c", "d", "e"), mt) end
for _ = 1, 100 do local t, u = two(); any(20, t, u) end
for gone = 17, 20 do local t, u = two(); print(any(20, t, u, gone)); print(t.s, u.s, rawget(t, "s"), rawget(u, "s"), log) end
