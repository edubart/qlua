-- 'select' with the extra arguments of the region's own function reads only the one asked for
local select = select
local function sum (...)
  local s = 0
  for i = 1, select("#", ...) do s = s + (select(i, ...) or 0) end
  return s
end
local s = 0
for i = 1, 60 do s = s + sum(i, 2.5, nil, i, 7) + sum() + sum(nil) end
print(s, sum(1, 2, 3, nil))
-- t2.val.extranil: more than there are; values of many types
local function show (from, to, ...)
  local r = ""
  for i = from, to do
    local v = select(i, ...)
    r = r .. (v == nil and "nil" or type(v) == "table" and v[1] or tostring(v)) .. " "
  end
  return r .. select("#", ...)
end
for i = 1, 40 do show(1, 6, i, "a", 1.5, {i}) end
print(show(1, 9, 1, "a", 2.5, {7}, true, false), show(1, 3), show(4, 6, nil, nil, nil))
-- t2.val.extrapos: from the end, and errors
local function last (n, ...)
  local s = 0
  for i = 1, 5 do s = s + select(n, ...) end
  return s
end
for i = 1, 40 do last(i % 3 + 1, i, i + 1, i + 2) end
print(last(-1, 1, 2, 3), last(-3, 1, 2, 3), last(3, 1, 2, 3), pcall(last, 0, 1, 2))
print(pcall(last, -4, 1, 2, 3))
print(pcall(last, 9, 1, 2, 3))
-- 'select' of another kind of index, and another function in its place
local function other (f, n, ...)
  local s = 0
  for i = 1, 5 do s = s + f(n, ...) end
  return s
end
for i = 1, 40 do other(select, 2, i, i + 1) end
print(other(select, "2", 5, 6), other(select, 2.0, 5, 6), other(select, "#x", 5, 6),
      other(function (n, a, b) return n + a * b end, 2, 5, 6))
-- the named form
local function named (...t)
  local s = 0
  for i = 1, t.n do s = s + (t[i] or 100) end
  return s, t[1], t[0], t[-1], t.m
end
for i = 1, 40 do named(i, nil, i) end
print(named(1, nil, 2.5), named())
local function namedat (i, ...t) local s = 0; for k = 1, 5 do s = s + (t[i] or 1) end return s end
for i = 1, 40 do namedat(i % 2 + 1, i, i) end
print(namedat(1, 4), namedat(2, 4), namedat(0, 4), namedat(-1, 4), namedat("n", 4), namedat(1.0, 4))
-- inlined, and the arguments changed from outside
local function inl (i) return sum(i, i + 1, 2) + select(2, i, 3 * i) end
s = 0
for i = 1, 60 do s = s + inl(i) end
print(s)
local function change (...)
  local s = 0
  for i = 1, 6 do
    s = s + select(2, ...)
    if i == 3 then debug.setlocal(1, -2, 1000) end
  end
  return s
end
for i = 1, 30 do change(i, i) end
print(change(1, 2))
