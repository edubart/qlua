-- Integer products and sums that a loop keeps ('keptsum', ljit_r_tr.c): a
-- product of what the loop does not change, and a sum that comes again in the
-- same turn, until one of its operands gets another value

local function run (name, f, ...)
  local r
  for _ = 1, 40 do r = table.pack(pcall(f, ...)) end
  for i = 1, r.n do r[i] = tostring(r[i]) end
  print(name, table.concat(r, " ", 1, r.n))
end
local function fill (n, v)
  local t = {}
  for i = 1, n do t[i] = v and v + i or i end
  return t
end

run("matrix", function (n)
  local a, b, c = fill(n * n, 0.5), fill(n * n, 1.25), fill(n * n, 0.0)
  for i = 1, n do for k = 1, n do
    local f = a[(i - 1) * n + k]
    for j = 1, n do c[(i - 1) * n + j] = c[(i - 1) * n + j] + f * b[(k - 1) * n + j] end
  end end
  return c[1], c[n + 1], c[n * n]
end, 9)

local M = {}; M.__index = M
function M.get (m, x, y) return m.d[(y - 1) * m.w + x] end
function M.set (m, x, y, v) m.d[(y - 1) * m.w + x] = v end
local function new (w, h, v) return setmetatable({w = w, h = h, d = fill(w * h, v)}, M) end
run("class", function (m)
  for y = 2, m.h do for x = 1, m.w do
    m:set(x, y, m:get(x, y) * 0.5 + m:get(x, y - 1))
  end end
  return m:get(1, 2), m:get(m.w, m.h)
end, new(12, 10, 0.5))
run("another width", function (m)  -- (the product is another one from there on)
  local s = 0
  for y = 1, 6 do for x = 1, 12 do
    s = s + m:get(x, y) + m:get(x, y)
    if x == 7 and y == 4 then m.w = 11 elseif x == 9 then m.w = 12 end
  end end
  return s
end, new(12, 10))
run("sum changes", function (t, n)
  local s, d = 0, 0
  for x = 1, n do
    s = s + t[x + d]; d = d + 1; t[x + d] = s & 255
    s = s + t[x + d]; d = d - 1; t[x + d] = t[x + d] + 1
  end
  return s, t[1], t[n], t[n + 1]
end, fill(80), 60)
run("in a branch", function (t, n)
  local s, d = 0, 3
  for x = 1, n do
    s = s + t[x + d]
    if x % 5 == 0 then d = 4 - d end
    t[x + d] = t[x + d] + 1; s = s + t[x + d]
  end
  return s, t[4], t[n]
end, fill(80), 60)
run("itself", function (t, n)  -- (the sum goes to one of its operands)
  local s = 0
  for i = 1, n do
    local x, y = i & 3, i & 7
    x = x + y; s = s + t[x + 1]
    x = x + y; s = s + t[x + 1]; t[x + y + 1] = t[x + y + 1] + 1
    x = x * y; y = x * y; s = s ~ y
  end
  return s
end, fill(40), 60)
run("wraps", function (n)
  local big, s = math.maxinteger, 0
  for i = 1, n do
    s = s ~ (big * (n + 7) + i) ~ (big * n + i)
  end
  return s
end, 50)
local up = 5
run("upvalue", function (t, n)
  local s = 0
  for i = 1, n do
    s = s + t[i + up] + up * n; t[i + up] = s & 63
    if i % 20 == 0 then up = up ~ 2; s = s + t[i + up] end
  end
  return s, up
end, fill(80), 60)
run("floats", function (t, n)  -- (an operand of another type, in the middle)
  local s, w = 0, 3
  for y = 1, 6 do
    if y == 5 then w = 3.0 end
    for x = 1, n do s = s + t[(y - 1) * w + x]; t[(y - 1) * w + x] = s % 100 end
  end
  return s
end, fill(80), 30)
run("left", function (t, n)  -- (the loop is left between the two)
  local k
  for y = 1, 4 do for x = 1, n do
    k = y * 10 + x
    if not t[k] then return "end", k, x, y end
    t[y * 10 + x] = t[k] + 1
  end end
end, fill(60), 30)
run("no item", function (t, n)  -- (a store of nil: it is not there any more)
  local c = 0
  for x = 1, n do
    local d = 2
    t[x + d] = x; if t[x + d] then c = c + 1 end
    t[x + d] = nil; if not t[x + d] then c = c + 100 end
    t[x + d] = c
  end
  return c, t[3], t[n + 2]
end, fill(50), 40)
run("goes on", function (t, n)  -- (an operand gets the sum)
  local s = 0
  for i = 1, n do
    local x, y = i & 3, i & 7
    s = s + t[x + y + 1]; t[x + y + 1] = i
    s = s + t[x + y]; t[x + y] = t[x + y] + 1
    x = x + y; s = s + t[x + y]
  end
  return s
end, setmetatable(fill(60), {__index = function () return 3 end}), 60)
do  -- the operand is a constant that is only written for the inlined function
  local d = fill(60)
  local o = setmetatable({}, {__add = function (_, k) return d[k + k] end})
  run("metamethod", function (n)
    local s = 0
    for i = 1, n do s = s + (o + 1) * 3 + (o + 2) * 5 + (o + 9); d[4] = i end
    return s
  end, 60)
end
