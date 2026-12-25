-- the value compiler: tables that are never made, and instructions as in tier 1
-- (LUA_JIT_VAL=2) that find them real in their slots
local function out (...) io.write(table.concat({...}, " "), "\n") end

-- one lives over a '..', another one ends before it
local function over (n)
  local s, r = 0, ""
  for i = 1, n do
    local p, q = {x = i, y = 2}, {i, i + 1}
    s = s + q[1] * q[2]
    r = "v" .. i
    s = s + p.x * p.y
  end
  return s, r
end
out(over(200))

-- the variable of a loop: it is real in each turn
local function acc (n)
  local a = {v = 0, w = 0.5}
  for i = 1, n do
    a = {v = a.v + i, w = a.w * 0.5 + 1}
    if i % 50 == 0 then out(a.v .. "|" .. a.w) end
  end
  return a.v, a.w
end
out(acc(200))

-- two ways, with a '..' on one of them
local function ways (n)
  local s = 0
  for i = 1, n do
    local p = {x = i, y = 1}
    if i % 3 == 0 then p.x = #("a" .. i); p = {x = p.x, y = p}; p.y = 7 end
    s = s + p.x + p.y
  end
  return s
end
out(ways(200))

-- objects in objects, and one held twice
local function nest (n)
  local s, last = 0
  for i = 1, n do
    local a = {k = i}
    local b = {a = a, b = a, 1, 2, i}
    local c = function () return b end
    b.a.k = b.a.k + 1
    s = s + b.b.k + c().a.k + #b
    last = b
  end
  return s, last.a.k, tostring(last.a == last.b)
end
out(nest(200))

-- a list with the results of a call, and one without a known end
local function list (n)
  local s = 0
  for i = 1, n do
    local t = {i, math.max(i, 100), select(2, i, i + 1, i + 2)}
    local u = {i, 2, x = 3}
    s = s + #t + t[4] + u[1] + u.x
  end
  return s
end
out(list(200))

-- a counted loop whose turn begins with an object made in the one before
local function chain (n)
  local s, prev = 0, {n = 0}
  for i = 1, n do
    s = s + prev.n
    local name = "k" .. (i % 7)
    prev = {n = #name + i, [1] = s}
  end
  return s, prev.n, prev[1]
end
out(chain(300))

-- the collector runs while an object is only in registers
local function garbage (n)
  local s, keep = 0, {}
  for i = 1, n do
    local p = {i, {i + 1}}
    local str = "some longer string to fill the memory " .. i
    p[3] = str
    keep[i % 10 + 1] = p
    s = s + p[1] + p[2][1] + #p[3]
  end
  return s, keep[4][3], keep[4][2][1]
end
out(garbage(3000))

-- a comparison that is refused after one of its ways is known ('__eq')
do
  local mt = {__eq = function (a, b) return a.v == b.v end}
  local x, y, z = setmetatable({v = 1}, mt), setmetatable({v = 1}, mt), {v = 1}
  local other = {y, x, z}
  local function cmp (n)
    local r
    for i = 1, n do
      local a, b = x, other[i % 3 + 1]
      r = i .. ""
      if a == b then r = r .. "=" elseif b ~= y then r = r .. "!" end
      if i > n - 5 then out(r .. a.v) end
    end
  end
  cmp(100); cmp(101); cmp(102)
end
