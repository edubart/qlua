-- regions: where a table is expected in a slot or an element and another
-- value comes (guards of the table loads in ljit_s_tm.c: ldt, chkt, agett).
-- Hot with tables first, then every other type, also in the middle.
local function str(v)
  local t = math.type(v)
  if t == "float" then return string.format("%.17g", v) end
  if t or type(v) == "string" or v == nil then return tostring(v) end
  return type(v)
end
local function P(name, ok, ...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = str(t[i]) end
  print(name, ok, table.concat(t, " "))
end

local function field(o, n, w)          -- the parameter's first use
  local s = w
  for i = 1, n do
    s = s * 3; s = s + o.x; s = s ~ i; s = s & 0xffff
    s = s + o.x; o.x = i
  end
  return s
end
local function elem(a, n, w)
  local s = w
  for i = 1, n do
    s = s * 3; s = s + a[1]; s = s ~ i; s = s & 0xffff
    s = s + a[2]; a[1] = i
  end
  return s
end
local function nested(m, n, w)         -- a table loaded from an array
  local s = w
  for i = 1, n do
    s = s * 3; s = s + m[i][1]; s = s ~ i; s = s & 0xffff
    s = s + m[i][2]; s = s + m[1].x
  end
  return s
end
local function late(o, p, n, w, at)     -- the slot changes in the loop
  local s = w
  for i = 1, n do
    s = s * 3; s = s + o.x; s = s ~ i; s = s & 0xffff
    if i == at then o = p end
    s = s + o.x; s = s * 5 & 0xffff
  end
  return s
end
local function list(o, n, w)            -- follows a chain
  local s = w
  for i = 1, n do
    s = s * 3; s = s + o.x; s = s ~ i; s = s & 0xffff
    o = o.next
  end
  return s
end

local function nlate(m, p, n, w, at)   -- the array itself changes
  local s = w
  for i = 1, n do
    s = s * 3; s = s + i; s = s ~ i; s = s & 0xffff
    local e = m[i]
    s = s + e[2]; s = s + e[1]; s = s & 0xffff
    if i == at then m = p end
  end
  return s
end
local alt = {}
local function gen(n, w, at)            -- the array in a temporary slot
  local s = w
  for i = 1, n do
    s = s * 3; s = s + i; s = s ~ i; s = s & 0xffff
    s = s + (i > at and alt[2] or alt[1])[i][1]
    s = s + alt[1][i][2]
  end
  return s
end

local function mk() return {7, 8, x = 9} end
local function matrix(n) local m = {} for i = 1, n do m[i] = mk() end return m end
local function chain(n, last)
  local o = last
  for i = 1, n do o = {x = i, next = o} end
  return o
end
getmetatable("").__index = function(s, k)   -- strings and numbers with fields
  return k == "x" and 3 or k == 1 and 4 or k == 2 and 5 or k == "next" and s or string[k]
end
getmetatable("").__newindex = function() end
local up = setmetatable({}, {__index = function(_, k) return 6 end, __newindex = function() end})
for r = 1, 4 do
  P("field", pcall(field, mk(), 100, 1)); P("elem", pcall(elem, mk(), 100, 1))
  P("nested", pcall(nested, matrix(100), 100, 1))
  P("late", pcall(late, mk(), mk(), 100, 1, 50))
  P("nlate", pcall(nlate, matrix(100), matrix(100), 100, 1, 50))
  alt[1], alt[2] = matrix(100), matrix(100) P("gen", pcall(gen, 100, 1, 50))
  P("list", pcall(list, chain(101), 100, 1))
end
local bad = {"str", 5, 2.5, false, true, print, io.stdout, coroutine.create(print), up}
for k = 1, #bad + 1 do
  local v = bad[k]
  P("field", pcall(field, v, 100, 1)); P("elem", pcall(elem, v, 100, 1))
  P("nested", pcall(nested, v, 100, 1))
  local m = matrix(100); m[50] = v
  P("nested50", pcall(nested, m, 100, 1))
  P("late", pcall(late, mk(), v, 100, 1, 50))
  P("nlate", pcall(nlate, matrix(100), v, 100, 1, 50))
  alt[1], alt[2] = matrix(100), v P("gen", pcall(gen, 100, 1, 50))
  P("list", pcall(list, chain(50, v), 100, 1))
  P("again", pcall(field, mk(), 100, 1))
end
getmetatable("").__index, getmetatable("").__newindex = string, nil
