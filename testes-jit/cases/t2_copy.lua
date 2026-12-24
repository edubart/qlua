-- tier 2: a MOVE is done late, when one of its two slots changes (state
-- COPY of ljit_r_tr.c), and inner loops have separate nodes for their first
-- iteration.  Prints values after the copies' sources changed, in loops
-- that leave in the middle, across calls and through dead slots.
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
local out = {}
local function P(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%.17g", t[i]) or tostring(t[i]) end
  out[#out + 1] = table.concat(t, " ")
end

local function rot(n)          -- a chain of copies, each source overwritten
  local a, b, c, d = 1, 2, 3, 4.5
  for i = 1, n do a, b, c = b, c, a + b; d = c + d end
  return a, b, c, d
end
P(rot(10)); P(rot(60))

local function old(x) return x end
local function dst(n)          -- the result slot is the source of a copy
  local e, s = 1, 0
  for i = 1, n do
    local f = ((e - 0.5) % 7) + i
    s = s + f
    e = old(i)
    local g = e
    e = e + 1
    s = s + g * e
  end
  return e, s
end
P(dst(5)); P(dst(100))

local function idx(n)          -- copies of the control variable
  local last, s = 0, 0
  for i = 1, n do
    local j = i
    if i % 3 == 0 then s = s + last end
    last = j
    if s > 5000 then break end
  end
  return last, s
end
P(idx(10)); P(idx(400))

local function whl(n, a)       -- types that change after some iterations
  local i, p, q = 1, 0, 0
  while i <= n do
    q = p
    p = a[i] + 1
    i = i + 1
    if q ~= q then break end
  end
  return i, p, q
end
P(whl(8, {1, 2, 3, 4, 5, 6, 7, 8}))
P(whl(8, {1, 2, 3, 4.5, 5, 6.5, 7, 8}))
P(whl(8, {1, 2, 0/0, 4.5, 5, 6.5, 7, 8}))
P(pcall(whl, 8, {1, 2, 3, "4", 5, {}, 7, 8}))

local up = 3                   -- an upvalue, its copies, and stores to it
local function add(x, y) return x * y + x end
local function upv(n)
  local s = 0
  for i = 1, n do
    local u = up
    s = add(s, 0.5) + add(u, i)
    if i % 50 == 0 then up = up + 1 end
    s = s + u
  end
  return s, up
end
P(upv(20)); P(upv(200))

local fn = add                 -- the function called changes
local function sub(x, y) return x - y end
local function callee(n)
  local s = 0.0
  for i = 1, n do
    s = fn(s, 0.25) + i
    if i == 90 then fn = sub elseif i == 120 then fn = add end
    if s > 1e6 then s = 0.0 end
  end
  return s
end
P(callee(80)); P(callee(200)); P(callee(200))

local function dead(n, bad)    -- dead slots seen by a metamethod
  local seen
  local mt = setmetatable({}, {__add = function(a, b)
    local t = {}
    for i = 1, 40 do
      local nm, v = debug.getlocal(2, i)
      if not nm then break end
      if (nm ~= "(temporary)" or STRIPPED) then t[#t + 1] = type(v) == "number" and v or type(v) end
    end
    seen = table.concat(t, ","); return 1
  end})
  local s, v = 0, {}
  for i = 1, n do v[i] = i * 0.5 end
  v[bad] = mt
  for i = 1, n do
    local x = i
    s = s + add(x, 2) * add(s, 0.001) + v[i]
  end
  return s, seen
end
P(dead(5, 4)); P(dead(90, 80)); P(dead(90, 1)); P(dead(90, 2))
print(table.concat(out, "\n"))
