-- Regions: loops over 'ipairs' whose lists have items of one type, then of others, of
-- several, or none
local function sum (l)
  local s = 0.0
  for i, v in ipairs(l) do
    if type(v) == "number" then s = s * 0.5 + v * i
    elseif type(v) == "table" then s = s * 0.5 + #v
    elseif v then s = s * 0.5 + #tostring(v) else s = -s end
  end
  return s
end
local function each (l, f)
  local r = {}
  for i, v in ipairs(l) do r[#r + 1] = f(v, i) end
  return r
end
local function count (l) local n = 0; for _ in ipairs(l) do n = n + 1 end return n end
local function list (n, f) local l = {}; for i = 1, n do l[i] = f(i) end return l end
local kinds = {
  integers = list(30, function (i) return i end),
  floats = list(30, function (i) return i + 0.5 end),
  strings = list(30, function (i) return "s" .. i end),
  tables = list(30, function (i) return {i, i} end),
  booleans = list(30, function (i) return i % 3 == 0 end),
  mixed = list(30, function (i) return i % 5 == 0 and "x" or i % 7 == 0 and {} or i end),
  hole = list(30, function (i) if i ~= 17 then return i * 2 end end),
  one = {"a"}, none = {}, hash = {[1] = 1, [2] = "b", [4] = 3, x = 5},
  inherits = setmetatable({1, 2, "c"}, {__index = function (_, i) if i < 9 then return i / 2 end end}),
  parent = setmetatable({}, {__index = {1, "zwei", 3.5}}),
}
local names = {"integers", "floats", "mixed", "none", "strings", "tables", "booleans",
               "hole", "one", "hash", "inherits", "parent", "integers"}
for _, n in ipairs(names) do
  local l = kinds[n]
  local a, b, c
  for _ = 1, 30 do
    a = sum(l); b = each(l, function (v, i) return i == 3 and "3" or v end); c = count(l)
  end
  print(n, a, #b, c, pcall(sum, l), type(b[1]), type(b[3]))
end
-- the list changes in the loop
local function grow (l, x)
  local n = 0
  for i, v in ipairs(l) do
    n = n + i
    if v == x then l[#l + 1] = i < 20 and x or false end
    if i > 40 then l[i + 1] = nil end
  end
  return n, #l
end
for k = 1, 20 do print(grow({1, "x", 2.5}, k % 4 == 0 and "x" or 1), grow({"x", {}, "y"}, "x")) end
-- no table, and another iterator
for _, x in ipairs{5, "text", false} do print(pcall(sum, x)) end
local function over (f, t) local s = 0 for k, v in f(t) do s = s + k * #tostring(v) end return s end
for k = 1, 60 do
  local s = over(k % 20 == 19 and pairs or ipairs, k % 3 == 0 and {1, "abc", 2.5} or {k, k})
  if k % 7 == 0 then print(k, s) end
end
-- 'late' is in a register where such a loop begins, and must stay there
local OUT = {}
local function out(...) OUT[#OUT + 1] = table.concat({...}, ",") end
local rip = ipairs
local function arr(kind, n)
  local t = {}
  for i = 1, n do
    if kind == 1 then t[i] = i * 0.5
    elseif kind == 3 then t[i] = i % 3 == 0 and i or i + 0.25
    else t[i] = setmetatable({i, 2, x = i * 0.5}, {}) end
  end
  return t
end
local uip = rip
local function f1(A, B, m, at, late, other)
  local s, n, g, lip, i, keep = 0.0, 0, 0, ipairs, 0
  while i < m do i = i + 1
    for i1 in lip(A) do
      n = i1
    end
    for i1 in uip(B) do
      n = i1
    end
    if i == 25 then A = 7 end
    if late then out(i, s, n, g) end
    ::done::
  end
  return s, n, g
end
for it = 1, 40 do
  local late = it % 3 == 0
  for k, f in rip{f1} do
    local n1, n2 = ({5, 0, 1, 9, 17})[it % 5 + 1], ({3, 8, 0})[it % 3 + 1]
    local A, B = arr(it % 7 == 6 and it % 6 + 1 or 3, n1), arr(1, n2)
    if it % 11 == 5 then A = {}; for q = 6, 1, -1 do A[q] = q end end  -- (hash part)
    pcall(f, A, B, 30, it % 4 + 1, late, 1)
    uip = rip
  end
end
print(#OUT, table.concat(OUT, " "))
