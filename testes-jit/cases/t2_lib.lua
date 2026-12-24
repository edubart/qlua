-- library functions with a fast version, called from regions without a bridge
local remove, insert, unpack = table.remove, table.insert, table.unpack
local format, concat = string.format, table.concat

-- shifted items, and what a loop knows of others
local function shift (t, n)
  local s = 0.5
  for i = 1, n do
    s = s + t[1]
    local x = remove(t, 1)
    insert(t, 3, x + 1)
    insert(t, 1, x)
    s = s + remove(t, #t - 1) + #t
  end
  return s
end
for r = 1, 40 do
  local t = {}
  for i = 1, 60 do t[i] = i + (r % 2 == 0 and 0.25 or 0) end
  print(shift(t, 50), #t, concat(t, " "))
end

-- floats that a loop has checked, a carried item, a row: changed by the call
local function flt (t, u, n, v)
  local s = 0.5
  for j = 1, 2 do
    for i = 1, n do
      s = s + t[i]
      local x = remove(u, 1)
      insert(u, 1, v)
      insert(u, 2, v)
      remove(u, 2)
    end
  end
  return s
end
local function car (t, u, n, v)
  for j = 1, 2 do
    for i = 2, n do
      t[i] = t[i - 1] + 0.5
      remove(u, 1); insert(u, 1, v)
    end
  end
  return t[n]
end
local function row (o, m, n, v)
  local s = 0
  for j = 1, 2 do
    for i = 1, n do
      s = s + o.m[1][i]
      remove(m, 1); insert(m, 1, v)
    end
  end
  return s
end
local function fl (n)
  local t = {}
  for i = 1, n do t[i] = i + 0.5 end
  return t
end
for k = 1, 160 do
  local a, b, o = fl(20), fl(20), {m = {fl(20), fl(20)}}
  local late = k > 120
  print(k, pcall(flt, a, late and a or b, 20, late and (k % 2 == 0 and 7 or "8") or 0.5))
  print(k, pcall(car, a, late and a or b, 20, late and 7 or 0.5))
  local v = fl(20); v[3] = 100.5
  print(k, pcall(row, o, late and o.m or {fl(20), fl(20)}, 20, v))
end

-- results: fewer and more than wanted, none wanted, as arguments and returned
local function res (t, i)
  local a, b, c = unpack(t, 1, 2)
  unpack(t)
  local d = unpack(t)
  local e, f = remove(t, 1)
  insert(t, a)
  local g = insert(t, 1, remove(t, 1))
  return a + b + d + e, c, f, g
end
local function last (i) return format("%d|%5.2f", i, i / 3) end
local s = 0
for i = 1, 300 do
  local t = {i, i + 1, i + 2}
  local a, c, f, g = res(t, i)
  s = s + a + #last(i) + #tostring(i)
  assert(c == nil and f == nil and g == nil)
end
print(s, last(7))

-- the last argument comes from an open call that has one result
s = 0
for i = 1, 300 do
  s = s + #format("%d %d", i, math.floor(i / 7)) + #tostring(tostring(i / 2)) +
      #concat({i, i + 1}, tostring(i))
end
print(s)

-- strings, with integers and floats in registers all the while
local function str (n, w, up)
  local x, k, len = 0.5, 0, 0
  for i = 1, n do
    k = k + i; x = x * 1.0001 + i
    local a = format("%s=%d", w[i % #w + 1], k)
    local b = up(a)
    len = len + #b + #tostring(k) + #tostring(x) + #concat(w, ",")
    x = x + math.max(k, x, i) - math.min(i, x)
  end
  return x, k, len
end
print(str(400, {"a", "bc", "def"}, string.upper))
print(str(400, {"a", "bc", "def"}, string.lower))
-- another function at the same place, refused arguments, errors
for r = 1, 3 do
  print(str(50, {"a", 1, 2.5}, string.reverse))
  print(pcall(str, 50, {"a", {}, 2.5}, string.upper))
  print(pcall(str, 50, {"a"}, function (s) return s .. "x" end))
end
local mt = getmetatable("")
mt.__tostring = function (s) return "<" .. #s .. ">" end
print(str(50, {"a", "b"}, string.upper))
mt.__tostring = nil

-- tables that need not be created, with their fields behind the frames
local function vec (x, y, z, w) return {x = x, y = y, z = z, w = w} end
local function virt1 (t, n, s)
  local r = 0
  for i = 1, n do
    local p = vec(i, i + 0.5, s, t)
    local q = vec(i * 2, s, i - 1, r)
    local a, b = unpack(t)
    r = r + p.x * p.y + q.x + q.z + a + b + #p.z + #p.w + #q.y
    if q.w > 1e9 then r = 0 end
  end
  return r
end
local function virt2 (t, n, s)
  local r = 0
  for i = 1, n do
    local p = vec(i, i + 0.5, s, t)
    local a, b = s:byte(1, -1)
    r = r + p.x * p.y + a + b + #p.z + #p.w
  end
  return r
end
local function virt3 (t, n, s)
  local r = 0
  for i = 1, n do
    local p = vec(i, i + 0.5, s, t)
    local a = #format("%d%s", i, s) + #concat(t, s) + #tostring(i)
    insert(t, 2, remove(t, 1))
    r = r + p.x * p.y + a + #p.z + #p.w
  end
  return r
end
for r = 1, 40 do
  local t = {}
  for i = 1, 60 do t[i] = i * 1000 end
  print(virt1(t, 50, "hello world"), virt2(t, 50, "hello world 1234"),
        virt3(t, 50, "hello world"))
end

-- a variable that gets another library function
local which = string.upper
local function casing (n)
  local s, x = 0, 0.5
  for i = 1, n do
    x = x * 0.5 + i
    s = s + which(i % 2 == 0 and "aB" or "Bc"):byte() + x
  end
  return s
end
for r = 1, 60 do
  if r == 50 then which = string.lower elseif r == 55 then which = tostring end
  print(casing(30))
end

-- called in a function that is inlined, with little room for the stack
local function name (o, i) return tostring(o.n + i) end
local function names (o, n)
  local l = 0
  for i = 1, n do l = l + #name(o, i) end
  return l
end
local function deep (d, o)
  if d == 0 then return names(o, 20) end
  return (deep(d - 1, o))
end
for d = 1, 60 do print(d, deep(d, {n = d * 10})) end
print(coroutine.wrap(function () return deep(150, {n = 1.5}) end)())

-- a hook set in the loop sees each call
local seen = 0
local function hooked (n, at)
  local t = {}
  for i = 1, n do
    if i == at then debug.sethook(function (e) seen = seen + 1 end, "c") end
    t[1] = tostring(i)
  end
  debug.sethook()
  return t[1]
end
for i = 1, 10 do hooked(100, 0) end
print(hooked(100, 50), seen)
