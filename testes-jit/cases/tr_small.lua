-- tier 2: '==' of objects whose class has no '__eq' (t2.eq.meta), and calls
-- 'f(x, g(y))' of a function with one result, inlined (t2.open.none, nres, rettop)
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "table" or tostring(t[i]) end
  print(table.concat(t, " "))
end

-- objects: one class, two classes, '__eq' there from the start or set late
local EQ = [[
return function (a, n) local s = 0
  for q = 1, n do
    for i = 1, #a do local x = a[i]
      for j = 1, #a do if x == a[j] then s = s + 1 end if x ~= a[j] then s = s + 100 end end
    end
  end
  return s end]]
local calls = 0
local function same (x, y) calls = calls + 1; return x.v == y.v end
for k = 1, 5 do
  local C, D = {__index = {}}, {__index = {}}
  if k == 2 then C.__eq = same elseif k == 3 then D.__eq = same end
  local a = {}
  for i = 1, 4 do a[i] = setmetatable({v = i % 2}, i == 3 and D or C) end
  a[5] = {v = 1}
  local f = load(EQ, "=e")()
  show(k, f(a, 30), calls)
  if k == 4 then C.__eq = same elseif k == 5 then rawset(D, "__eq", same) end
  show(k, f(a, 30), calls); C.__eq = nil; D.__eq = nil; show(k, f(a, 3), calls)
end

-- open calls: one result, none on some way, more later, errors and a traceback
local OPEN = [[
local late, more = ...
local function one (x) return x * 2 end
local function some (x) if x > 0 then return x end end
local function none (x) if x == 5 then return end return x end
local function deep (x) return late(x) end
local function count (...) return select("#", ...) end
return function (n, at, new)
  local s = 0
  for i = 1, n do
    if i == at then late = new end
    s = s + count(i, one(i)) + count(some(i - 3)) * 10 + count(none(i % 7)) * 100
    s = s + count(i, i, i, one(i)); s = s + count(none(i % 7)) + math.max(1, none(i % 7))
    s = s + count(1, deep(i)) * 1000 + math.max(s, one(i)) + count(one(one(i)), one(i))
  end
  return s
end]]
for k, new in ipairs{math.abs, function (x) return x, x, x end, function () end, error, 7, tostring} do
  local f = load(OPEN, "=o")(math.abs)
  for _ = 1, 3 do f(20, 0) end
  show(k, f(20, 0)); show(k, pcall(f, 20, 11, new)); show(k, xpcall(f, debug.traceback, 9, 3, new))
end

-- '==' of objects whose class gets an '__eq', loses it and gets it again
for _, how in ipairs{"C.__eq = yes", "C[k] = yes", "rawset(C, k, yes)", "getmetatable(a).__eq = yes", "setmetatable(a, D)"} do
 for _, back in ipairs{"C.__eq = nil", "rawset(C, k, nil)"} do
  local C, D = {}, {__eq = function () return true end}
  local f = load([[local C, D, k, yes = ...
   return function (a, b, at) local n = 0
    for q = 1, 80 do
      if a == b then n = n + 1 end
      if q == at then ]] .. how .. [[ end
      if a == b then n = n + 1 end
      if q == at + 9 then ]] .. back .. [[; setmetatable(a, C) end
      if a ~= b then n = n + 1000 end
    end
    return n end]], "=e")(C, D, "__eq", function () return true end)
  local r = {}
  for n = 1, 40 do local a, b = setmetatable({}, C), setmetatable({}, C); r[#r + 1] = f(a, b, n % 4 == 0 and n or 200); C.__eq = nil end
  print(how, back, table.concat(r, " "))
 end end
