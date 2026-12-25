-- fields that hold integers and floats by turns
local mt = math.type
local function objs(n)
  local t = {}
  for i = 1, n do t[i] = {a = 0, b = i, c = i + 0.5, d = 0} end
  return t
end
local function show(t)
  local s = {}
  for i = 1, #t do
    local o = t[i]
    s[i] = string.format("%s %s %s %s", o.a, o.b, o.c, o.d)
  end
  print(table.concat(s, "|"))
end

-- 0 at first, floats later
local function add(t, x)
  for i = 1, #t do local o = t[i]; o.a = o.a + x * o.c; o.d = o.d - x end
end
local t = objs(6)
for k = 1, 40 do
  add(t, k % 3 == 0 and 2 or 0.25)
  if k % 7 == 0 then for i = 1, 6 do t[i].a = 0; t[i].d = 0 end end
end
show(t)

-- a copy keeps the type; what was just stored is read again
local function copy(t, n)
  local ints = 0
  for i = 1, n do
    local o, p = t[i % 6 + 1], t[(i + 1) % 6 + 1]
    o.a = p.b; p.d = o.a
    local x = p.d
    o.b = p.c; p.c = x
    ints = ints + (mt(x) == "integer" and 1 or 0)
  end
  return ints
end
t = objs(6)
for k = 1, 20 do print(copy(t, 50 + k)) end
show(t)

-- two names of one table: the store by the other one counts
local function alias(o, p, n)
  local s = 0
  for i = 1, n do
    o.a = o.b
    p.a = p.c
    s = s + o.a
    o.b, o.c = o.c, o.b + 1
  end
  return s
end
for k = 1, 12 do
  local o, p = {a = 0, b = 1, c = 2.5}, {a = 0, b = 1.5, c = 2}
  print(alias(o, p, 9), alias(p, p, 9), o.a, p.a, o.b, p.c)
end

-- integers that no float holds, the other zero, and no number at all
local function sum(t, n)
  local s = 0
  for i = 1, n do local o = t[i % #t + 1]; s = s + o.a; o.d = o.a end
  return s
end
t = objs(4)
t[2].a = 0.5; t[3].a = -0.0
for k = 1, 10 do print(sum(t, 40)) end
show(t)
t[1].a = (1 << 53) + 1; t[2].a = -0.0; t[4].a = -0.0
for k = 1, 4 do print(sum(t, 40)) end
show(t)
t[4].a = "7"
print(pcall(sum, t, 40)); show(t)
t[4].a = nil
print(pcall(sum, t, 40)); show(t)

-- negated, with more floats alive than there are registers
local function neg(o, n)
  local a, b, c, d, e, f, g, h = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5
  for i = 1, n do
    local x, y, z = -o.c, -a, -h
    a = b + x; b = c + y; c = d + z; d = -e; e = -f; f = -g; g = -h; h = a * 0.5
    o.c = x
  end
  return a + b + c + d + e + f + g + h
end
for k = 1, 5 do print(neg({c = 0.25}, 30)) end
