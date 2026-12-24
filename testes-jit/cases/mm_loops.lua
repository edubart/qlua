-- loops of the kind that will get metamethods inlined: accessors behind an
-- '__index' function, vectors with operators, with rare paths in the callee
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot = M.hot

-- a matrix whose methods come from a function; numbers index the rows
local methods = {}
function methods.get (m, i, j) return m.data[(i - 1) * m.n + j] end
function methods.set (m, i, j, v) m.data[(i - 1) * m.n + j] = v end
local rare = 0
local MT = {__index = function (m, k)
  if type(k) == "number" then rare = rare + 1; return m.data[k] end
  return methods[k]
end}
MT.__mul = function (a, b)
  local n = a.n
  local r = setmetatable({n = n, data = {}}, MT)
  for i = 1, n do
    for j = 1, n do
      local s = 0
      for k = 1, n do s = s + a:get(i, k) * b:get(k, j) end
      r:set(i, j, s)
    end
  end
  return r
end
MT.__eq = function (a, b)
  for i = 1, a.n * a.n do if a[i] ~= b[i] then return false end end
  return true
end
local function matrix (n, f)
  local m = setmetatable({n = n, data = {}}, MT)
  for i = 1, n do for j = 1, n do m:set(i, j, f(i, j)) end end
  return m
end
local function trace (m) local s = 0 for i = 1, m.n do s = s + m:get(i, i) end return s end
hot("matrix", function (it)
  local a = matrix(6, function (i, j) return i + j end)
  local b = matrix(6, function (i, j) return it % 5 == 4 and i * 0.5 or i - j end)
  if it % 7 == 6 then b.data[8] = "3" end                  -- a string is a number too
  if it == 40 then b.get = function (m, i, j) return 1 end end      -- shadowed
  if it == 45 then b.data[9] = nil end
  rare = 0
  local c = a * b
  return trace(c), trace(c * a), c == a * b, c == b, rare
end, 50)

-- vectors: objects that live for one expression
local V = {}
V.__index = V
local function vec (x, y, z) return setmetatable({x = x, y = y, z = z}, V) end
V.__add = function (a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function (a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function (a, b)
  if type(a) == "number" then return vec(a * b.x, a * b.y, a * b.z)
  elseif type(b) == "number" then return vec(a.x * b, a.y * b, a.z * b) end
  return a.x * b.x + a.y * b.y + a.z * b.z
end
V.__unm = function (a) return vec(-a.x, -a.y, -a.z) end
V.__len = function (a) return math.sqrt(a * a) end
V.__eq = function (a, b) return a.x == b.x and a.y == b.y and a.z == b.z end
V.__lt = function (a, b) return a * a < b * b end
V.__le = function (a, b) return a * a <= b * b end
V.__tostring = function (a) return a.x .. "," .. a.y .. "," .. a.z end
V.__concat = function (a, b) return tostring(a) .. tostring(b) end
V.__call = function (a, k) return a[k] end
local function vectors (n, p, d)
  local hits, last = 0, nil
  for i = 1, n do
    p = p + d * 0.5
    local q = 2 * p - -d
    if p < q then hits = hits + 1 end
    if p <= d or q == p then hits = hits + 10 end
    if #q > 8 then d = -d end
    last = q
    hits = hits + p("x") * 0
  end
  return hits, tostring(p), last .. d, #last
end
hot("vectors float", function () return vectors(30, vec(0.5, 0.25, 1.0), vec(1.0, 0.5, 0.25)) end)
hot("vectors int", function () return vectors(30, vec(1, 2, 3), vec(2, 2, 4)) end)
hot("vectors bad", function () return vectors(3, vec(1, 2, 3), vec(2, nil, 4)) end)
hot("vectors bad2", function () return vectors(3, vec(1, 2, 3), 7) end)
hot("vectors string", function () return vectors(5, vec("1", 2, 3), vec(1, 2, 3)) end)

-- the callee has loops, closures, upvalues, more slots than the caller
local total = 0
local L = setmetatable({}, {
  __add = function (a, b) local s = 0 for i = 1, b do s = s + i end total = total + s; return s end,
  __index = function (t, k) local fs = {} for i = 1, 3 do local c = i; fs[i] = function () c = c + k; return c end end
    return fs[1]() + fs[2]() + fs[3]() end,
  __lt = function (a, b) local a1, a2, a3, a4, a5, a6, a7, a8 = 1, 2, 3, 4, 5, 6, 7, 8
    return a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 == 36 end})
hot("callee", function ()
  total = 0
  local s, t = 0, 1.5
  for i = 1, 20 do
    s = s + (L + i) + L[i]
    t = t * 0.5 + s
    if L < L then s = s - i end
  end
  return s, t, total
end)

-- the result goes over an operand, or is not used
hot("aliases", function ()
  local V2 = {}
  local function new (v) return setmetatable({v = v}, V2) end
  V2.__add = function (a, b) return new((type(a) == "table" and a.v or a) + (type(b) == "table" and b.v or b)) end
  V2.__index = function (t, k) return k == "next" and new(rawget(t, "v") + 1) or nil end
  V2.__unm = function (a) return new(-a.v) end
  V2.__concat = function (a, b) return (type(a) == "table" and a.v or a) .. "|" .. (type(b) == "table" and b.v or b) end
  local a, b = new(1), new(2)
  local _
  for i = 1, 10 do
    a = a + b; b = a + b; a = a.next; b = -b; b = -b; _ = a + 1; _ = -a
    a = 1 + a; b = b + 1.0
  end
  local s = a
  s = s .. b .. a .. "end"
  return a.v, b.v, s, _.v
end)

-- recursion of a metamethod that is itself hot
local E = {}
E.__index = function (t, k) if k <= 1 then return k end return t[k - 1] + t[k - 2] end
hot("fib", function () return setmetatable({}, E)[12] end, 20)
hot("fib memo", function ()
  local n = 0
  local t = setmetatable({}, {__index = function (t, k) n = n + 1
    local v = k <= 1 and k or t[k - 1] + t[k - 2]; t[k] = v; return v end})
  local s = 0
  for i = 1, 40 do s = s + t[i] end
  return s, n
end, 20)

-- '__newindex' as a function, and strict globals
hot("newindex", function ()
  local log = 0
  local p = setmetatable({}, {__newindex = function (t, k, v) log = log + k * v; if k % 3 == 0 then rawset(t, k, v) end end})
  for j = 1, 3 do for i = 1, 10 do p[i] = i + j end end
  return log, #p, p[3], p[9], p[1]
end)
