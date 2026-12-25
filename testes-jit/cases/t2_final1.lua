-- found by the final review; the first three stopped only the self-check
-- decide: rejected 0;
-- a table that is a key of its own
local t = {1.5, 2.5, x = 1}
t[t] = 5
local function selfkey (n)
  local bad = 0
  for i = 1, n do
    local a = t[1]
    if t[t] ~= 5 then bad = bad + 1 end
    t[t] = 5
  end
  return bad
end
for r = 1, 5 do print(selfkey(200)) end

-- SETLIST writes an item that was read before
local function list (n, x)
  local s = 0
  for i = 1, n do
    local l = {x, [1] = i, i, 5}
    s = s + l[1] + l[2]
    l[1] = s
    l = {i, x, l[1]}
    s = s + l[1] + l[3] % 7
  end
  return s
end
for r = 1, 5 do print(list(100, r)) end

-- the item that is read is set in the turn before
local function field (l, v, n)
  local s = 0
  for i = n, 1, -1 do s = s + l[i + 1].pos.y + l[i + 1].pos.y; l[i] = v end
  return s
end
for c = 1, 80 do
  local l = {}
  for i = 1, 10 do l[i] = {pos = {y = i}} end
  assert(field(l, {pos = {y = 40}}, 9) == 660)
end

-- a float compared with an integer upvalue, without a register for that
local limit = 1000
local function ifcmp (n, x)
  local c, a, b, d, e, f, g, h = 0, 1, 2, 3, 4, 5, 6, 7
  for i = 1, n do
    x = x * 0.999 + 1.5
    a = a + b; b = b + d; d = d + e; e = e + f; f = f + g; g = g + h; h = h ~ i
    if x < limit then c = c + 1 end
  end
  return c, a, b, d, e, f, g, h
end
for r = 1, 5 do print(ifcmp(1000, 0.5)) end

-- a test of type() behind a call with all results of another
local type, max = type, math.max
local T = {}
for i = 1, 64 do T[i] = (i % 2 == 0) and i or "k" .. i end
local function g (i) if i > 5 then return i, 2, 3 end return 1 end
local function typed (n)
  local s, f = 0, 0.5
  for i = 1, n do
    s = s + max(g(i))
    for j = 1, 4 do
      f = f * 0.5 + j
      if type(T[(i + j & 63) + 1]) == "number" then s = s + 1 end
    end
  end
  return s, f
end
for r = 1, 5 do print(typed(500)) end
