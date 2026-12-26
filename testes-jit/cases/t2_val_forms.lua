-- rare forms of loops, calls and library functions in regions
-- mutate: t1.lib.find.i
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]):gsub("table: 0x%x+", "table") end
  print(table.concat(t, " "))
end
local function runs (name, f, ...)  -- (xpcall: f is not inlined)
  local r
  for i = 1, 5 do r = table.pack(xpcall(f, function (m) return m end, ...)) end
  show(name, table.unpack(r, 1, r.n))
end

-- string.find: no start is given (nil)
local S = {"hello wide world", "o", "a.b"}
local function find (n, i)
  local r = 0
  for k = 1, n do r = r * 0.5 + (string.find(S[k & 1 | 1], ".b", i, true) or string.find(S[1], "o", i) or 99) end
  return r
end
runs("find nil", find, 30, nil); runs("find 6", find, 30, 6); runs("find 6.0", find, 30, 6.0)
runs("find '6'", find, 30, "6"); runs("find 6.5", find, 30, 6.5); runs("find -3", find, 30, -3)

-- string.byte at constants far outside
local function byte (s, n)
  local r = 0
  for i = 1, n do
    r = r + (s:byte(1 << 40) or 1) + (s:byte(0) or 2) + (s:byte(-(1 << 40)) or 3) + (s:byte(-1) or 4)
    s = s .. "x"
  end
  return r
end
runs("byte", byte, "ab", 20)

-- a library function as the iterator
local function lib (f, s, c) local n = 0; for k in f, s, c do n = n + 1; s[1] = nil; if n > 9 then break end end return n end
for i = 1, 5 do show("rawget", pcall(lib, rawget, {7, 8, 9}, 1), select(2, pcall(lib, next, {7, 8, x = 1}, 1))) end
-- pairs and next from a key on
local function from (t, k)
  local n, s = 0, 0
  for j, v in next, t, k do n = n + 1; s = s + v end
  return n, s
end
runs("next from 2", from, {1, 2, 3, 4, 5}, 2); runs("next from 5", from, {1, 2, 3, 4, 5}, 5)
runs("next from none", from, {1, 2, 3}, 9); runs("next from nil", from, {1, 2, x = 5}, nil)

-- limits of loops far away
local function far (n)
  local s = 0
  for k = 1, n do
    for i = -3, -1e18 do s = s + i end
    for i = 1, -1e16, 1 do s = s + i end
    for i = math.maxinteger - 2, 1e300 do s = s + (i & 7) end
    for i = math.mininteger + 2, -1e300, -1 do s = s + (i & 7) end
    for i = 1, 2.9 do s = s + i end
  end
  return s
end
runs("far limits", far, 20)

-- setmetatable: on a table of many fields, and of itself
local mt = {__index = function (t, k) return k end}
local function big (n)
  local s = 0
  for i = 1, n do
    local t = setmetatable({a = i, b = 1, c = 2, d = 3, e = 4, f = 5, g = 6, h = 7, i = 8, j = 9, k = 10,
      l = 11, m = 12, n = 13, o = 14, p = 15, q = 16, r = 17, s = 18}, mt)
    s = s + t.a + t.s + #t.zz
  end
  return s
end
runs("many fields", big, 30)
local function own (n)
  local s = 0
  for i = 1, n do
    local t = {v = i}; t.__index = t
    setmetatable(t, t)
    s = s + t.v + (rawget(t, "w") or 1)
    if getmetatable(t) == t then s = s + 1 end
  end
  return s
end
runs("own metatable", own, 30)

-- named varargs of an inlined function
local function va (...t) return t.n * 10 + (t[1] or 5) + (t.x or 0) end
local function args (n) local s = 0; for i = 1, n do s = s + va(i, 2) + va() + va(nil, i, 3) end return s end
runs("named varargs", args, 30)

-- values without the usual operators
local smt = getmetatable("")
smt.__unm = function (s) return #s end
local function minus (n) local s, x = 0, "four"; for i = 1, n do s = s + -x end return s end
runs("minus a string", minus, 30)
smt.__unm = nil; runs("minus a string", minus, 30)
debug.setmetatable(true, {__tostring = function (b) return b and "yes" or "no" end})
local function bools (n) local s = 0; for i = 1, n do s = s + #tostring(i > 9) + #tostring(true) end return s end
runs("tostring of booleans", bools, 30)
debug.setmetatable(true, nil); runs("tostring of booleans", bools, 30)

-- pcall of what is no function
local C = setmetatable({}, {__call = function (self, a) return a + 1 end})
local function calls (f, n) local s = 0; for i = 1, n do local ok, r = pcall(f, i); s = s + (ok and r or 1000) end return s end
runs("pcall of a table", calls, C, 30); runs("pcall of an empty one", calls, {}, 30)
runs("pcall of a file", calls, io.stdout, 30); runs("pcall of nil", calls, nil, 30)

-- new items with float keys
local function keys (n)
  local t, s = {}, 0
  for i = 1, n do t[i + 0.5] = i; t[i * 2.0] = i end
  for k, v in pairs(t) do s = s + v end
  return s, #t, t[2], t[3.5]
end
runs("float keys", keys, 30)

-- metamethods in metamethods
local function deep (d) return setmetatable({}, {__index = d == 0 and function (t, k) return k * 2 end or
  function (t, k) return deep(d - 1)[k + 1] end}) end
local function nested (o, n) local s = 0; for i = 1, n do s = s + o[i] end return s end
for d = 0, 6 do runs("nested " .. d, nested, deep(d), 20) end
