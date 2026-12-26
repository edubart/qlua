-- fields and items of temporary tables that are nil on one way: the metamethod is
-- called there, and the length is not that with the item
local T = {}
for _, v in ipairs {"s", 1, 2.5, T, true} do
  local mt = {__index = {x = v == 1 and 7 or v == 2.5 and 7.5 or "def"}}
  local get = load([[
    local mt = ...
    local function show(x) return x end
    return function (n, v)
      local s, last = 0, nil
      for i = 1, n do
        local o = setmetatable({x = v}, mt)
        if i % 3 == 0 then o.x = nil end
        if o.x == v then s = s + 1 end
        if i % 6 == 0 then last = o.x end
      end
      return s, last
    end]])(mt)
  local log = 0
  local set = load([[
    local mt = ...
    return function (n, v, w)
      for i = 1, n do
        local o = setmetatable({x = v}, mt)
        if i % 3 == 0 then o.x = nil end
        o.x = w
      end
    end]])({__newindex = function (t, k, x) log = log + 1 end})
  local len = load([[
    return function (n, v)
      local s = 0
      for i = 1, n do
        local o = {v, v, v}
        if i % 3 == 0 then o[3] = nil end
        s = s + #o
      end
      return s
    end]])()
  for i = 1, 200 do get(30, v); set(30, v, v); len(30, v) end
  local a, b = get(30, v)
  print(a, b == T or b, log, len(30, v))
end

-- a field that is a table or nil, read again after the test: its fields are read there
local function f(os, n, f)
  local s = 0
  for i = 1, n do
    local o, p = os[i % #os + 1], os[i * i % #os + 1]
    local x = o.b
    for j = 1, 3 do
      if x then
        p.a = false
        local u = o.b
        s = s + u.k
      end
    end
    o[f] = {k = i}
  end
  return s
end
for r = 1, 40 do
  local os = {}
  for i = 1, 4 do os[i] = {}; if i % 3 ~= 0 then os[i].a = i end end
  io.write(f(os, r, "b"), " ")
end
print()

-- comparisons of a value of any type with constants that are no strings
local function eq(n, t)
  local c = 0
  for i = 1, n do
    local v = t[i % #t + 1]
    if v == 0.5 then c = c + 1 end
    if v == false then c = c + 100 end
    if type(v) == "string" then c = c + 10000 end
  end
  return c
end
for i = 1, 100 do eq(100, {0.5, 2.5, false, "x"}) end print(eq(100, {0.5, 1.5, false, "x"}))

-- the results that a C function does not give are nil, also in compiled code
local mt = {}
local function a(n) local r, z for i = 1, n do r, z = math.max(i, 2.5) end return r, z end
local function b(n) local r, z for i = 1, n do r, z = math.min(i, 2.5) end return r, z end
local function c(n) local r, z for i = 1, n do r, z = setmetatable({}, mt) end return type(r), z end
local function d(n, t) local r, z for i = 1, n do r, z = math.abs(t[i % 2 + 1]) end return r, z end
local function e(n, t) local r, z for i = 1, n do r, z = type(t[i % 3 + 1]) end return r, z end
local function g(n, t) local r, z for i = 1, n do r, z = math.sqrt(t[i % 2 + 1]) end return r, z end
for r = 1, 40 do a(100) b(100) c(100) d(100, {1, 2.5}) e(100, {1, 2.5, "x"}) g(100, {4, 2.25}) end
print("max", a(10)) print("min", b(10)) print("setmetatable", c(10)) print("abs", d(10, {1, 2.5}))
print("type", e(10, {1, 2.5, "x"})) print("sqrt", g(10, {4, 2.25}))
print "constant index"
local function num() if nil then elseif x then end end
local function f(os, n, k)
  local s, last, keep = 0.0, nil, {}
  for i = 1, n do
    local o, p = os[i % #os + 1], os[i * i % #os + 1]
    do local u = o.b if u then keep[1] = u end end
    num(o[k])
    last = p.a
  end
end
for r = 1, 40 do
  local os = {}
  for i = 1, 4 do
    local o = {}
    if i == 1 then o.c = 's' o.c = 's' else o.b = 's' o.a = nil end
    os[i] = o
  end
  pcall(f, os, 12, "b")
end
print "ok"
