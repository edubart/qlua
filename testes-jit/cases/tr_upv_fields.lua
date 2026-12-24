-- Regions: fields of a table that is an upvalue, and global variables, have the
-- code of fields of a slot's table.  The table changes under them: by a store to
-- the upvalue, or to another that is the same variable, in a metamethod, in the
-- frame that has the variable; the field gets other types, moves, or has none.
local function P (...) print(...) end
local cfg = {x = 1.5, y = 2, z = "s", sub = {k = 3}}
local big = {a = 1, b = 2, c = 3, d = 4, e = 5, y = 0.5, x = 7, sub = {k = 0.25}}
local function read (n)
  local s = 0.0
  for i = 1, n do s = s + cfg.x * cfg.y + cfg.sub.k + #cfg.z end
  return s
end
big.z = "longer"
for r = 1, 6 do P(read(200)); if r % 2 == 0 then cfg, big = big, cfg end end
-- the store is in the loop, between two uses
local function swap (n)
  local s = 0.0
  for i = 1, n do
    s = s + cfg.x
    if i % 50 == 0 then local t = cfg; cfg = big; big = t end
    s = s + cfg.x
  end
  return s
end
for r = 1, 4 do P(swap(330)) end
-- in every turn, tables of one layout for long, then one of another
local one, list = {v = 1.5, w = 0}, {}
for i = 1, 400 do list[i] = {v = i + 0.5, w = i} end
local function each (n)
  local s = 0.0
  for i = 1, n do
    s = s + one.v
    one = list[i]
    s = s + one.v * 2.0
  end
  return s
end
for r = 1, 4 do P(each(400)) end
list[300] = {a = 1.5, b = 2.5, c = 3.5, d = 4.5, e = 5.5, f = 6.5, g = 7.5, v = 0.25}
for r = 1, 4 do P(each(400)) end
-- a metamethod stores to the upvalue
local four = {a = 1.5, b = 2.5, c = 3.5, v = 4.5}
local eight = list[300]
local turn = 0
local function other () turn = turn + 1; one = turn % 3 == 0 and four or eight; return 1.0 end
local function meta (n, t, u)
  local s = 0.0
  for i = 1, n do
    s = s + one.v + t.q + one.v
    s = s + (u + i) + one.v
    s = s + (u < u and 1 or 2) + one.v
  end
  return s
end
local mt = {__index = other, __add = other, __lt = other}
for r = 1, 4 do P(meta(300, setmetatable({}, mt), setmetatable({}, mt))) end
for r = 1, 4 do P(meta(300, setmetatable({q = 0.5}, mt), setmetatable({}, mt))) end
-- stores to fields; new, absent and changing ones; a finalizer's metatable
local st = {n = 0, f = 0.5, s = ""}
local function count (n)
  for i = 1, n do
    st.n = st.n + 1
    st.f = st.f * 0.5 + st.n
    st.s = i
    if i % 100 == 0 then st.late = i end
  end
  return st.n, st.f, st.s, st.late
end
for r = 1, 3 do P(count(250)) end
st.n = 0.5; P(count(250)); st.f = 7; P(count(250)); st.late = nil; P(count(90))
st.n = "10"; P(count(3)); st.n = nil; P(pcall(count, 3))
local log = 0
st = setmetatable({f = 1, s = 1}, {__index = function (t, k) log = log + 1; return 5 end,
                                   __newindex = function (t, k, v) log = log + v end})
P(count(120)); P(log)
st = 5; P(pcall(count, 3)); st = "x"; P(pcall(count, 3))
debug.setmetatable(5, {__index = {n = 1, f = 2, s = 3, late = 4}, __newindex = {}})
st = 5; P(count(200)); debug.setmetatable(5, nil)
-- globals
GN, GF, GT = 0, 0.5, {v = 1}
local function globs (n)
  for i = 1, n do GN = GN + i; GF = GF + GN; GT.v = GT.v + GF end
  return GN, GF, GT.v
end
for r = 1, 3 do P(globs(200)) end
GN = 1.5; P(globs(200)); GT = setmetatable({}, {__index = {v = 1}}); P(globs(200))
for i = 1, 100 do _G["filler" .. i] = i end
P(globs(200))
GF = nil; P(pcall(globs, 3)); GF = "2"; P(globs(3))
-- two upvalues that are one variable; the variable of a frame below, or of
-- the running coroutine
local function pair ()
  local t = {q = 1}
  local u = {q = 2.5, r = 1, w = 2, qq = 3, l = 4}
  local function a (n)
    local s = 0.0
    for i = 1, n do s = s + t.q; u = {q = i}; s = s + t.q end
    return s
  end
  return a, function () return u end, function (x) t = x end
end
local a, getu, sett = pair()
P(a(200))
for i = 1, 4 do
  if debug.getupvalue(a, i) == "u" then
    for j = 1, 4 do
      if debug.getupvalue(a, j) == "t" then debug.upvaluejoin(a, j, a, i) end
    end
  end
end
P(a(200)); P(a(200)); P(getu().q)
local function frame (n)
  local t = {q = 1.5}
  local function f (m) local s = 0.0; for i = 1, m do s = s + t.q + t.q end return s end
  local s = 0.0
  for i = 1, n do
    s = s + f(3)
    if i == n // 2 then t = {p = 1, o = 2, q = 4} end
    s = s + t.q
  end
  return s, f(100)
end
for i = 1, 3 do P(frame(200)) end
local co = coroutine.wrap(function ()
  while true do local x, y = frame(150); coroutine.yield(x + y) end
end)
for i = 1, 3 do P(co()) end
