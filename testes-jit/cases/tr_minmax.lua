-- regions: math.min and math.max with 2 or 3 arguments of one type, and
-- math.ceil, in registers: NaNs, the zeros, equal values, operands and results
-- in one register or in slots, other types, and the dead slots the C functions
-- leave ('collectgarbage("stop")': these are cleared when it runs)
-- dead temporaries only show in functions without debug information, where a region
-- stores them (no slot has a name there)
local function stripped () return debug.getinfo(3, "l").currentline < 0 end
collectgarbage("stop")
local min, max, ceil = math.min, math.max, math.ceil
local nan, inf = 0/0, 1/0
local MX, MN = math.maxinteger, math.mininteger
local function fmt (x)
  if type(x) ~= "number" then return type(x) == "string" and x or type(x) end
  if x ~= x then return (string.pack(">d", x):byte(1) >= 128) and "-nan" or "nan" end
  return math.type(x) == "float" and string.format("%a", x) or tostring(x)
end
local function P (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = fmt(t[i]) end
  print(table.concat(t, " "))
end

local function two (a, b, n)
  local r, s
  for i = 1, n do r = min(a, b); s = max(a, b) end
  return r, s
end
local function three (a, b, c, n)
  local r, s
  for i = 1, n do r = min(a, b, c); s = max(a, b, c) end
  return r, s
end
local function up (x, n)
  local r
  for i = 1, n do r = ceil(x) end
  return r
end
local flts = {0.0, -0.0, nan, -nan, 1.5, -2.5, inf, -inf, 3.0}
local ints = {0, 3, -4, MX, MN, 3}
for r = 1, 8 do two(0.5, 1.5, 40); three(0.5, 1.5, 2.5, 40) end
for _, a in ipairs(flts) do
  for _, b in ipairs(flts) do
    P(a, b, two(a, b, 3))
    for _, c in ipairs(flts) do P(a, b, c, three(a, b, c, 3)) end
  end
end
two = load(string.dump(two)); three = load(string.dump(three))
debug.setupvalue(two, 1, min); debug.setupvalue(two, 2, max)
debug.setupvalue(three, 1, min); debug.setupvalue(three, 2, max)
for r = 1, 8 do two(1, 2, 40); three(1, 2, 3, 40) end
for _, a in ipairs(ints) do
  for _, b in ipairs(ints) do
    P(a, b, two(a, b, 3))
    for _, c in ipairs(ints) do P(a, b, c, three(a, b, c, 3)) end
  end
end
for _, x in ipairs{0.5, -0.5, 0.0, -0.0, 2.0, -7.25, 7.000000000000001, 2^52 + 0.5, 2^53, 2^62, 2^63 - 1024,
                   2^63, -2^63, -2^63 - 2048, 2^70, inf, -inf, nan, 5, -5, MX, MN, 1e-310} do
  for r = 1, 3 do up(x, 30) end
  P(x, up(x, 3))
end
-- other types: the library itself
for _, t in ipairs{{1, 2.5}, {2.5, 1}, {2, 2.0}, {2.0, 2}, {"a", "b"}, {MX, 2^63}} do
  P(two(t[1], t[2], 3)); P(three(t[1], t[2], t[1], 3)); P(three(t[2], t[2], t[1], 3))
end
print(pcall(two, 1, nil, 3)); print(pcall(three, 1, 2, {}, 3)); print(pcall(up, "x", 3))
P(up("2.5", 3))
-- another function than the one compiled for
do
  local function f (g, a, b, c, n)
    local r, s = 0, 0
    for i = 1, n do r = g(a, b); s = g(a, b, c) end
    return r, s
  end
  for r = 1, 8 do f(min, 1, 2, 3, 30) end
  P(f(max, 1, 2, 3, 5)); P(f(function (...) return select("#", ...) end, 1, 2, 3, 5)); P(f(min, 3, 2, 1, 5))
end

-- the result in the register of an operand, operands twice
local function same (a, b, c, n)
  local s = 0
  for i = 1, n do
    b = min(a, b); c = max(a, b, c); a = min(b, c, a) + i % 3; b = max(c, a, c) - b
    c = min(c, c, b); s = s + max(a, a); c = max(b, c, b) - i
  end
  return a, b, c, s
end
for r = 1, 8 do P(same(r, 7 - r, r % 3, 40)) end
for r = 1, 8 do P(same(r + 0.5, 7.25 - r, r % 3 + 0.0, 40)) end
local lcs = {}
for i = 0, 40 do lcs[i] = i * 7 % 11 end
for r = 1, 5 do  -- (as an edit distance)
  local s = 0
  for i = 1, 40 do
    local d = lcs[i - 1]
    lcs[i] = min(lcs[i] + 1, d + 1, i % 3 + d)
    s = s + lcs[i]
  end
  print(s)
end
local function wide (n)
  local a, b, c, d, e, f, g = 1, -2, 3, -4, 5, -6, 7
  local p, q, u, v, w, x, y, z = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5
  for i = 1, n do
    a = min(b, c, d) + i; b = max(e, f); c = min(g, a, i); d = max(c, b, e) - i; e = ceil(p) + min(f, g)
    f = max(a, g) - 5; g = min(e, i)
    p = min(q, u, v) + 1; q = max(w, x); u = min(y, z, p) + 0.5; v = max(u, z, q); w = min(p, x) + z
    x = max(y, w) / 2; y = min(z, u, x) + 1; z = max(p, q, v) * 0.5
  end
  return a, b, c, d, e, f, g, p, q, u, v, w, x, y, z
end
for r = 1, 8 do P(wide(20 + r)) end

-- dead slots
local D = setmetatable({}, {__add = function ()
  local s = {}
  for i = 1, 250 do
    local n, v = debug.getlocal(2, i)
    if n == nil then break end
    if type(v) == "number" and (n ~= "(temporary)" or stripped()) then s[#s + 1] = i .. "=" .. fmt(v) end
  end
  print(table.concat(s, " "))
  return 0
end})
for _, e in ipairs{"min(x, y)", "max(x, y, i + 0.5)", "min(i, 3)", "max(i, 3, k)", "ceil(x)", "ceil(i)",
                   "min(y, x, x) + max(x, y)", "ceil(y) + ceil(k)"} do
  local f = assert(load(([[
    local min, max, ceil, D, sel = ...
    return function (x, y, k, n)
      do local a, b, c, d, e, f, g, h = 11, 12, 13, 14, 15, 16, 17, 18 end
      local r = 0
      for i = 1, n do r = %s end
      local s = D + 0
      return r, sel(1, 2, 3, 4, 5, 6, 7, 8, 9)
    end]]):format(e)))(min, max, ceil, D, function (...) return select("#", ...) end)
  for r = 1, 12 do P(e, f(r + 0.25, 4.5, 5, 40)) end
end
-- in an inlined function
local function clamp (x, lo, hi) return max(lo, min(x, hi)) end
local function cl (n)
  local s, t = 0, 0.0
  for i = 1, n do s = s * 3 + clamp(i % 17, 4, 9); t = t * 0.5 + clamp(i / 7, 1.5, 3.25) end
  return s, t
end
for r = 1, 8 do P(cl(40 + r)) end
