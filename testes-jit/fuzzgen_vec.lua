-- testes-jit/fuzzgen_vec.lua SEED > prog.lua
-- Variables of a loop that get a new object in each turn (vectors, sums,
-- accumulators): operators and methods with arithmetic, calls and other
-- objects in their constructors, objects swapped, kept, compared and shown,
-- metatables changed on the way, yields, errors and hooks in the methods.
-- Run: testes-jit/fuzz.sh --gen vec --stock --seeds 1..2000
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local function chance (p) return R(100) <= p end
local out = {}
local function w (s) out[#out + 1] = s end
w("-- fuzzgen_vec.lua seed " .. seed)
w[[
local V, W = {}, {}; V.__index = V; W.__index = W
local keep, log, sw, cnt, co = {}, {}, true, 0, false
local function half (x) return x * 0.5 end
local function hit () cnt = cnt + 1; return cnt end
local function show (v, d)
  if type(v) ~= "table" then return math.type(v) == "float" and ("%.10g"):format(v) or tostring(v) end
  local m = getmetatable(v); d = (d or 0) + 1
  if d > 4 then return "..." end
  return (m == V and "V" or m == W and "W" or "-") .. "(" .. show(rawget(v, "x"), d) .. "," ..
         show(rawget(v, "y"), d) .. "," .. show(rawget(v, "z"), d) .. ")"
end]]
local nums = {"0", "1", "2", "0.5", "-1", "3.0", "1e3"}
local function num (d)
  local r = R(9)
  if d > 1 or r <= 4 then return pick{"a.x", "a.y", "b.x", "b.y", "a.x", "k", pick(nums)} end
  if r == 5 then return "half(" .. num(d + 1) .. ")" end
  if r == 6 then return "-(" .. num(2) .. ")" end
  if r == 7 and chance(20) then return "hit()" end
  return "(" .. num(d + 1) .. pick{" + ", " - ", " * ", " / "} .. num(d + 1) .. ")"
end
local function ctor (cl)
  local f = "x = " .. num(0) .. " % 1000, y = " .. num(0) .. " % 1000"
  if chance(20) then f = "y = " .. num(0) .. " % 97, x = " .. num(1) .. " % 97" end
  if chance(15) then f = f .. ", z = " .. pick{"a", "b", "k", "1", "a.z", "nil"} end
  return "setmetatable({" .. f .. "}, " .. cl .. ")"
end
local names = {"__add", "__sub", "__mul", "__div", "__unm"}
for _, cl in ipairs{"V", "W"} do
  for _, n in ipairs{"__add", "__sub", "__mul", "__div", "add", "scale", "mix"} do
    w("function " .. cl .. "." .. n .. " (a, b)")
    w("  local k = 2; if type(b) == 'number' then k = b; b = a elseif type(a) == 'number' then k = a; a = b end")
    if chance(12) then w("  if a.x > " .. R(900) .. " then return " .. pick{"a", "b", ctor(cl)} .. " end") end
    if chance(6) then w("  if co and cnt % 7 == 3 then cnt = cnt + 1; coroutine.yield(show(a)) end") end
    if chance(6) then w("  if a.y == b.x then keep[#keep % 9 + 1] = " .. pick{"a", "b"} .. " end") end
    if chance(4) then w("  if a.x > 990 then error('big', 0) end") end
    if chance(15) then w("  local r = " .. ctor(cl) .. (chance(50) and "; r.y = r.y + 1" or "") .. "; return r")
    else w("  return " .. ctor(chance(90) and cl or "sw and V or W")) end
    w("end")
  end
  w("function " .. cl .. ".dot (a, b) return a.x * b.x + a.y * b.y end")
  w("function " .. cl .. ".__unm (a) local b, k = a, 1; return " .. ctor(cl) .. " end")
end
local vars = {"p", "q", "r"}
local function obj (d)
  local r = R(10)
  if d > 2 or r <= 3 then return pick(vars) end
  if r <= 7 then return "(" .. obj(d + 1) .. pick{" + ", " - ", " * ", " / "} ..
                        (chance(70) and obj(d + 1) or pick{"0.5", "2", "i"}) .. ")" end
  if r == 8 then return "(-" .. obj(d + 1) .. ")" end
  return obj(d + 1) .. ":" .. pick{"add", "scale", "mix"} .. "(" .. (chance(70) and obj(d + 1) or pick{"0.5", "3"}) .. ")"
end
local function stat (d)
  local r = R(16)
  if r <= 8 then w("    " .. pick(vars) .. " = " .. obj(0))
  elseif r == 9 then w("    local t = " .. obj(0) .. "; " .. pick(vars) .. " = " .. pick{"t", "t + p", "t * 0.5"})
  elseif r == 10 then w("    p, q = q, p")
  elseif r == 11 then w("    s = s + " .. pick(vars) .. pick{".x", ".y", ":dot(q)"})
  elseif r == 12 and d < 2 then
    w("    if " .. pick{"i % 3 == 0", "p.x > q.x", "p.y < 50", "i > 300", "p == q"} .. " then"); stat(d + 1)
    if chance(40) then w("    else"); stat(d + 1) end
    w("    end")
  elseif r == 13 then w("    if i % " .. pick{"7", "50", "333"} .. " == 1 then keep[i % 5 + 1] = " .. pick(vars) .. " end")
  elseif r == 14 then w("    " .. pick(vars) .. "." .. pick{"x", "y", "z"} .. " = " .. pick{"i", "p.y", "0.25", "q"})
  elseif r == 15 and d < 2 then
    w("    for j = 1, " .. R(4) .. " do"); stat(d + 1); w("    end")
  elseif r == 16 and chance(30) then w("    if i == 350 then " .. pick{"sw = false", "V.__add = W.__sub", "V.scale = V.mix",
      "V.__index = W", "debug.sethook(function () cnt = cnt + 1 end, 'c'); debug.sethook()"} .. " end")
  end
end
for f = 1, 3 do
  w("local function f" .. f .. " (n, p, q, r)"); w("  local s = 0")
  w("  for i = 1, n do")
  for _ = 1, R(1, 4) do stat(0) end
  w("  end"); w("  return show(p), show(q), show(r), show(s)"); w("end")
end
w[[
local function new (x, y, c) return setmetatable({x = x, y = y}, c) end
for u, f in ipairs{f1, f2, f3} do
  for t = 1, 6 do
    local c = t == 5 and W or V
    local a, b, d = new(t, 2, c), new(0.5, 1.5, c), new(3, t * 0.25, V)
    print(u, t, pcall(f, t == 6 and 700 or 120, a, b, d))
    print(show(a), show(b), show(d), cnt)
  end
  sw = true; co = true
  local th = coroutine.wrap(function () return "end", pcall(f, 200, new(1, 2, V), new(2, 1.5, V), new(1, 1, V)) end)
  for i = 1, 60 do local r = {th()}; print(table.unpack(r)); if r[1] == "end" then break end end
  co = false
end
for i = 1, 9 do io.write(show(keep[i]), " ") end print()]]
print(table.concat(out, "\n"))
