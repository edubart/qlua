-- regions: a set that gives a key present with nil a value anchors the
-- table at the end of the frame (R[maxstacksize], T_CITOP in
-- ljit_s_table.c, as luaV_finishset does).  With an inlined callee that
-- slot is one of the callee's: a pending copy of it ('a = leaf(i)' done
-- late) must not read the table, nor may a value tracked in it survive.
local function leaf(x) return x + 1 end
local function two(x, y) local z = x + y return z, x end

local function field(a, o, n)
  local s = 0
  for i = 1, n do
    a = leaf(i)
    o.g = nil
    o.g = -3
    s = s + i * 2 ~ 5
  end
  return a, s
end

local function fieldv(a, o, n)       -- the value set is the copy itself
  local s, b = 0, 0
  for i = 1, n do
    a, b = two(i, 3)
    o.g = nil
    o.g = a
    s = s + a; s = s ~ b
  end
  return a, b, s
end

local function index(a, o, k, n)
  local s = 0
  for i = 1, n do
    a = leaf(i)
    o[k] = nil
    o[k] = i
    s = s + i * 2 ~ 5
  end
  return a, s
end

GG = 1
local function glob(a, n)
  local s = 0
  for i = 1, n do
    a = leaf(i)
    GG = nil
    GG = i
    s = s + i * 2 ~ 5
  end
  return a, s
end

local function nest(a, o)            -- used after the inner loop
  local q = 5
  for i = 1, 3 do
    for j = 1, 6 do
      a = leaf(i)
      o.g = nil
      o.g = -3
    end
    a = a & q
  end
  return a
end

local function str(v) return type(v) == "table" and "table!" or tostring(v) end
local function P(name, ...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = str(t[i]) end
  print(name, table.concat(t, " "))
end
for r = 1, 3 do
  P("field", pcall(field, 5, {f = 1, g = 2}, 300))
  P("fieldv", pcall(fieldv, 5, {f = 1, g = 2}, 300))
  P("index", pcall(index, 5, {f = 1, g = 2}, "g", 300))
  P("global", pcall(glob, 5, 300))
end
for r = 1, 100 do
  local ok, v = pcall(nest, 5, {f = 1, g = 2})
  if r % 33 == 1 then P("nest", ok, v) end
end
