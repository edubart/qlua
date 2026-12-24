-- tier 2: tables that do not leave a region are not created (ljit_r_virt.h):
-- where they must be made after all, all names of one are the same table, what
-- the debug library sees, and what is not known of their fields (points t2.virt.*)
local C = {k = 5} C.__index = C
local function new(x, y) return setmetatable({x = x, y = y}, C) end
local function id(v) return v end
local keep = {}
-- some leave: in a loop, on one way, twice, as a field of another
local function some(n)
  local last, s = nil, 0
  for i = 1, n do
    local r = new(i, i + 0.5)
    if i % 50 == 0 then keep[#keep + 1] = r keep[#keep + 1] = r end
    if i % 70 == 0 then keep[#keep + 1] = {r, r, x = new(r, 1)} end
    s = s + r.x * r.y
    last = r
  end
  return last, s
end
for _ = 1, 3 do
  local l, s = some(200)
  print(l.x, l.y, s, #keep, keep[1] == keep[2], keep[1] ~= keep[4], getmetatable(l) == C)
  local t = keep[3] == keep[1] and keep[4] or keep[3]
  print(t[1] == t[2], t.x and t.x.x == t[1], rawlen(t))
  keep = {}
end
-- two names of one table, on two ways; fields written through either
local function names(n)
  local s, p = 0, new(0, 0)
  for i = 1, n do
    local a = {x = i, y = 1}
    local b = a
    if i % 3 == 0 then b = {x = 7, y = 2} end
    b.x = b.x + 1
    if a == b then s = s + a.x else s = s + a.x * 10 end
    p, a = a, p
    s = (s + p.x + a.x) % 100003
  end
  return s
end
print(names(100), names(1000))
-- a table used in the next turn, beside the new one of the same constructor
local function prev(n)
  local p, s = {x = 0, y = 0}, 0
  for i = 1, n do
    local q = {x = i, y = p.x}
    s = s + q.y * 2 + p.x
    if i % 90 == 0 then keep[#keep + 1] = p keep[#keep + 1] = q end
    p = q
  end
  return s, p.x, p.y
end
print(prev(50)) print(prev(500))
for i = 1, #keep do io.write(keep[i].x, ":", keep[i].y, " ") end print()
-- fields: missing ones, nil, new keys, keys of another type, the class
local function fields(n)
  local c, s = 0, 0
  for i = 1, n do
    local v if i % 7 ~= 0 then v = i end
    local r = new(i, v)
    if r.y == nil then c = c + 1 end
    if r.z then c = c + 1000 end
    s = s + r.k + (rawget(r, "k") or 1)
    r.x = nil if r.x then c = c + 5000 end
    r.w = i s = s + r.w + (r[1] or 0)
    r[1] = i s = s + #r
    local n2 = 0 for _ in pairs(r) do n2 = n2 + 1 end
    s = s + n2
  end
  return c, s
end
print(fields(200)) C.z = 1 print(fields(20)) C.z = nil print(fields(20))
-- lists
local function lists(n)
  local s = 0
  for i = 1, n do
    local t = {i, i * 2, nil, 4}
    local u = {i, i + 1, i % 9 == 0 and 5 or nil}
    s = s + t[1] + t[2] + (t[3] or 1) + t[4] + #{1, 2, i} + (u[3] or 0) + u[2]
    if i % 60 == 0 then print(#t, u[1], u[2], u[3], select("#", table.unpack(u, 1, 3))) end
  end
  return s
end
print(lists(200))
-- a table in itself, and in one that it holds
local function cycle(n)
  local s = 0
  for i = 1, n do
    local a = {x = i, y = 1}
    local b = {x = a, y = 2}
    a.y = a s = s + a.y.y.x
    a.x = b s = s + b.x.x.x.y.y.y.x.y
  end
  return s
end
print(cycle(200))
-- the debug library sees them, also those that are not read any more
local function see(n)
  local s = 0
  for i = 1, n do
    local r = new(i, 2)
    s = s + r.x
    if i == n - 5 then
      for j = 1, 9 do
        local k, v = debug.getlocal(1, j)
        if k == "r" then print(k, v.x, v.y, getmetatable(v) == C) end
      end
    end
  end
  return s
end
print(see(100), see(100))
-- errors, yields and hooks with one around
local function err(n) for i = 1, n do local r = new(i, 1) if i == 90 then error(r) end end end
local ok, r = pcall(err, 100) print(ok, r.x, r.y, getmetatable(r) == C)
local co = coroutine.wrap(function(n) local s = 0 for i = 1, n do local r = new(i, 2) if i % 50 == 0 then coroutine.yield(r) end s = s + r.x + r.y end return s end)
repeat r = co(200) print(type(r) == "table" and r.x or r) until type(r) == "number"
-- finalizers and weak tables are none of theirs
local dead = 0
local G, K = {__gc = function() dead = dead + 1 end}, {__mode = "k"}
for i = 1, 100 do local x = setmetatable({a = i}, G) local y = setmetatable({a = i}, K) end
collectgarbage() collectgarbage() print(dead)
local L = {} L.__index = L                 -- it gets '__gc' later
local function late(n) local s = 0 for i = 1, n do local x = setmetatable({a = i}, L) s = s + x.a end return s end
print(late(100)) L.__gc = G.__gc dead = 0 print(late(100)) collectgarbage() collectgarbage() print(dead > 95)
-- setmetatable: of a table that has one, protected, with a wrong argument
local P = setmetatable({}, {__metatable = "no"})
print(pcall(function() for i = 1, 100 do setmetatable(P, C) end end))
for _, m in ipairs {5, "x"} do print(pcall(function() for i = 1, 100 do local t = setmetatable({x = 1}, i < 90 and C or m) end end)) end
local function twice(n) local s = 0 for i = 1, n do local t = setmetatable(setmetatable({x = i}, C), i % 2 == 0 and {__index = {k = 1}} or nil) s = s + (t.k or 0) + t.x end return s end
print(twice(100))
local function own(n) local s = 0 for i = 1, n do local m = {__index = function(t, k) return i end} local o = setmetatable({b = 1}, m) s = s + o.a + o.b end return s end
print(own(100))
-- a table with a key '__index' gets real: its flags must not say it has none
local function meta(n) local s, C = 0, {k = 7} for i = 1, n do
  local m = {__index = C, x = i} s = s + m.x + (setmetatable({}, m).k or 1000)
end return s end
print(meta(300))
-- methods: the class changes, its table gets longer, the key goes
function C:len() return self.x + self.y end
local function meth(n, m)
  local s = 0
  for i = 1, n do
    if i == m then C.len = function(self) return 1000 end end
    if i == m + 5 then for j = 1, 9 do C["n" .. j] = j end end
    if i == m + 9 then C.len = nil end
    s = s + new(i, 1):len()
  end
  return s
end
print(meth(100, 200)) print(pcall(meth, 100, 60))
C.len = function(self) return self.x end
local D = {__index = function(t, k) return function(self) return self.x * 2 end end}
local function meth2(n, m) local s = 0 for i = 1, n do s = s + setmetatable({x = i}, i > m and D or C):len() end return s end
print(meth2(100, 200), meth2(100, 50))
C.__index = nil print(pcall(meth2, 100, 200)) C.__index = C
-- 'type': its result only in a test, in a variable, twice, after a goto
local vals = {{}, "a", 1, 2.5, false, print, 3, setmetatable({}, C)}
local function types(n)
  local c, last = {0, 0, 0, 0}, nil
  for i = 1, n do
    local v = vals[i % 8 + 1]
    if type(v) == "table" then c[1] = c[1] + 1 elseif type(v) == "string" then c[2] = c[2] + 1
    elseif type(v) ~= "number" then c[3] = c[3] + 1 end
    local t = type(v) if t == "number" then c[4] = c[4] + 1 end
    if i % 100 == 0 then last = t end
    local w = {x = i} if type(w) == "table" and type(w.x) == "number" then c[4] = c[4] + w.x end
  end
  return last, table.concat(c, " ")
end
print(types(100)) print(types(801))
local type0 = type
local function types2(n) local c = 0 for i = 1, n do if i == 60 then type = function() return "table" end end if type(i) == "table" then c = c + 1 end end return c end
print(types2(100)) type = type0 print(types2(50))
-- a number changes its register at a constructor that leaves for a collection
C.__mul = function(a, b) return new(a * b.x, a) end
local function reg(n, q) for i = 1, n do q = 2.25 * q end return q end
local bad = 0
for i = 1, 400 do local q = reg(5, new(2.5, 1)) if q.x ~= 2.5 * 2.25 ^ 5 or q.y ~= 2.25 then bad = bad + 1 end end
print(bad)
-- a local that a closure has, which its own function does not read any more
local get
local function capt(m, c)
  local p = {x = 0} get = function() return p.x end
  local n = 0
  for i = 1, m do p = {x = i, y = 1} n = n + p.x + p.y + p.x if i == c then return end end
end
bad = 0
for i = 1, 200 do capt(20, i % 19 + 1) if get() ~= i % 19 + 1 then bad = bad + 1 end end
print(bad)
-- a constant in the place of a function
local function g(x) return x + 1 end
local function repl(n, v)
  local s = 0
  for i = 1, n do
    local t = {f = g, y = i} s = s + t.f(i)
    if i == n - 2 then t.f = 5 end
    s = s + t.y + t.f(2)
  end
  return s
end
print(pcall(repl, 50)) print(pcall(repl, 400))
-- both kinds of userdata have one name
local function isud(x) if type(x) == "userdata" then return 1 end return 0 end
local function uds(v, n) local c = 0 for i = 1, n do c = c + isud(v) if type(v) ~= "userdata" then c = c + 1000 end end return c end
print(uds(io.stdout, 100), uds(1, 100))
