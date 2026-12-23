-- Numeric for loops: limits, steps, types, errors, the loop variable.
local L = dofile "../_lib.lua"
local maxi, mini, huge = math.maxinteger, math.mininteger, math.huge
local function run(a, b, c)
  local n, first, last = 0, nil, nil
  for i = a, b, c do
    n = n + 1
    first = first == nil and i or first
    last = i
    if n >= 12 then break end
  end
  return n, first, last
end
local function run1(a, b) local n, last = 0 for i = a, b do n = n + 1; last = i; if n >= 12 then break end end return n, last end
local vals = {0, 1, 3, -3, 10, maxi, maxi - 2, mini, mini + 2, 0.5, 2.0, -0.5, 1e18, 2 ^ 53, 2 ^ 63, -(2 ^ 63), huge, -huge, 0 / 0, "2", {}}
local steps = {1, -1, 2, -3, 0, maxi, mini, 0.25, -0.5, 0.0, 1e300, huge, 0 / 0, "1"}
for i, a in ipairs(vals) do
  for _, b in ipairs(vals) do
    local out = {L.show(pcall(run1, a, b))}
    for _, c in ipairs(steps) do out[#out + 1] = L.show(pcall(run, a, b, c)) end
    print(L.show(a, b), table.concat(out, "|"))
  end
end
-- constants in the code: other instructions and other checks
for _, r in ipairs{"1, 3", "3, 1", "1, 3, 2", "3, 1, -1", "1, 0", "1.0, 3", "1, 3.5", "1, 2, 0.5", "math.maxinteger - 1, math.maxinteger",
    "math.mininteger + 1, math.mininteger, -1", "math.maxinteger - 1, math.huge", "math.mininteger, math.mininteger + 5, 3",
    "math.mininteger, math.maxinteger, math.maxinteger", "math.maxinteger, math.mininteger, math.mininteger", "1, 3, 0", "1, 'x'", "'1', 2",
    "1, 2, {}", "nil, 1", "0.1, 1, 0.1", "1, 0.1, -0.1", "-1, -3, -1", "0, -0.0", "1, math.huge, math.maxinteger // 2"} do
  local f = assert(load("local t = {} for i = " .. r .. " do t[#t + 1] = i end return table.unpack(t)", "=loop"))
  L.case(r, f)
end
-- the loop variable: closures keep their own; an outer variable with its name
local fs = {}
for i = 1, 5 do local j = i * 2; fs[i] = function(d) j = j + d; return i, j end end
for i = 5, 1, -1 do L.p(fs[i](i), fs[i](1)) end
local i = "outer"
for i = i == "outer" and 1 or 0, 2 do local i = i + 0.5; L.p(i) end
print(i)
-- nested loops with limits that depend on the outer ones, break, goto continue
L.case("nest", function(n)
  local s, c = 0, 0
  for i = 1, 10 do
    for j = i, 10, i do
      if (i + j) % 7 == 0 then goto next end
      for k = j, i, -1 do
        if k == n then break end
        s = s + i * j - k; c = c + 1
      end
      ::next::
    end
  end
  return s, c
end)
-- the limit is evaluated once; the step may be anything
L.case("once", function()
  local calls, lim = 0, 5
  local function f() calls = calls + 1; return lim end
  local s = 0
  for i = 1, f(), 1 do lim = 100; s = s + i end
  return calls, s
end)
-- sums that leave the integers, wrap or become floats
L.case("wrap", function(n) local s = maxi - 5; for i = 1, 10 do s = s + i end return s end)
L.case("tofloat", function(n) local s = 1; for i = 1, 70 do s = s * 2; if i == 65 then s = s + 0.5 end end return s end)
L.case("acc", function(n) local s = 0; for i = 0.1, 1, 0.1 do s = s + i end return s end)
-- generic for: iterators of every kind
local function iter(t, k) k = k + 1; if t[k] then return k, t[k] end end
L.case("iter", function() local s = "" for k, v in iter, {"a", "b", "c"}, 0 do s = s .. k .. v end return s end)
L.case("callable", function()
  local s, c = 0, setmetatable({}, {__call = function(_, lim, k) k = k + 1; if k <= lim then return k, k * k end end})
  for k, v in c, 5, 0 do s = s + v end
  return s
end)
L.case("wrap", function() local s = 0 for v in coroutine.wrap(function() for i = 1, 9 do coroutine.yield(i) end end) do s = s + v end return s end)
L.case("gmatch", function() local t = {} for a, b in ("k=v, x=y"):gmatch "(%w+)=(%w+)" do t[#t + 1] = b .. a end return table.concat(t) end)
L.case("closing", function()
  local log = {}
  local c = setmetatable({}, {__close = function(_, e) log[#log + 1] = "closed " .. tostring(e) end})
  for i in function(_, k) k = (k or 0) + 1 if k < 5 then return k end end, nil, nil, c do log[#log + 1] = i if i == 3 then break end end
  local ok, e = pcall(function() for i in function() return 1 end, nil, nil, c do error("in loop", 0) end end)
  return table.concat(log, " "), e
end)
L.case("notcallable", function() for x in 3 do end end)
L.case("notcallable2", function() local t = {} for x in t.x do end end)
L.case("nilerror", function() for x in pairs(nil) do end end)
