-- tier 2 (t2bi): math.floor / math.sqrt / math.abs called in loop regions
-- become register operations under identity guards on the callee: hoisted
-- to the entry for an upvalue or a slot the loop never writes, at the call
-- otherwise.  floor of a float with no integer result (out of range,
-- NaN, inf) deopts; what the C function pushes above the call (its result
-- in the dead slot R[A+2]) is written as the real call leaves it.  Every
-- value is printed; run by run.sh
-- dead temporaries only show in functions without debug information, where a region
-- stores them (no slot has a name there)
local function stripped () return debug.getinfo(3, "l").currentline < 0 end
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local floor, sqrt, abs = math.floor, math.sqrt, math.abs
local function S(v)
  if type(v) == "table" or type(v) == "function" then return type(v) end
  if type(v) ~= "number" then return tostring(v) end
  return (tostring(v):gsub("%-nan", "nan")) .. ":" .. math.type(v)
end

-- upvalue callee (hoisted guard), every argument kind
local vals = {2.5, -2.5, 3, -3, 0.0, -0.0, 2^53 + 1, 2^62.5, -2^62.5,
  2^63, -2^63, -2^63 - 2048, 2^63 - 1024, 1/0, -1/0, 0/0, 1e-310,
  math.mininteger, math.maxinteger, 7.999999999999999, -7.000000000000001}
local function fl (t, n)
  local acc, last = 0, 0
  for i = 1, n do
    local x = t[i]
    last = floor(x)
    acc = acc + i
  end
  return last, acc
end
local function fl2 (x, n)  -- float argument in a register
  local r = 0
  for i = 1, n do r = floor(x * i) end
  return r
end
local function sq (x, n)
  local r = 0
  for i = 1, n do r = sqrt(x + i) end
  return r
end
local function sqi (k, n)  -- integer argument
  local r = 0
  for i = 1, n do r = sqrt(k * i) end
  return r
end
local function ab (x, n)
  local r = 0
  for i = 1, n do r = abs(x - i) end
  return r
end
for _, v in ipairs(vals) do
  local t = {}
  for i = 1, 8 do t[i] = v end
  case("floor " .. S(v), function () return S(fl(t, 8)) end)
  case("floor2 " .. S(v), function () return S(fl2(v, 4)) end)
  case("sqrt " .. S(v), function () return S(sq(v, 4)) end)
  case("abs " .. S(v), function () return S(ab(v, 4)) end)
end
case("sqrt int", function () return S(sqi(3, 6)), S(sqi(-3, 6)) end)
-- range changes in the middle of a loop: the deopt runs the real call
local function flmix (t, n)
  local r, s = 0, 0
  for i = 1, n do r = floor(t[i]); s = s + r end
  return r, s
end
local mix = {1.5, 2.5, 3.5, 4.5, 2^70, 6.5, 0/0, 8.5, -1/0, 10.5, 11, 12.5}
case("floor mix", function ()
  local r, s = flmix(mix, #mix)
  return S(r), S(s)
end)
local mix2 = {}
for _, v in ipairs{2^63, -2^63 - 2048, 0/0, 1/0, -1/0, 2^63 - 1024, -2^63} do
  for i = 1, 4 do mix2[#mix2 + 1] = i + 0.5 end
  mix2[#mix2 + 1] = v
end
case("floor mix2", function (it)
  local out = {}
  for k = 5, #mix2, 5 do
    local r, s = flmix(table.move(mix2, k - 4, k, 1, {}), 5)
    out[#out + 1] = S(r) .. "/" .. S(s)
  end
  return table.concat(out, " ")
end)

-- the callee changes between calls: upvalue, parameter, and a slot the
-- loop writes (guard at the call)
local F = floor
local function upf (x, n)
  local r = 0
  for i = 1, n do r = F(x + i) end
  return r
end
local function slotf (f, x, n)
  local r = 0
  for i = 1, n do r = f(x + i) end
  return r
end
local function callf (f, g, x, n, k)
  local r, s = 0, 0
  for i = 1, n do
    local h = f
    if i > k then h = g end
    r = h(x + i)
    s = s + r
  end
  return r, s
end
local function twice (x) return x * 2 end
local fns = {floor, sqrt, abs, twice, math.ceil, floor}
case("upvalue callee", function (it)
  local out = {}
  for k = 0, 11 do  -- (sqrt and abs: same result type, no other guard)
    F = (k % 4 == 3) and fns[(it + k) % #fns + 1] or (k % 2 == 0) and sqrt or abs
    out[#out + 1] = S(upf(0.5, 5))
  end
  F = floor
  return table.concat(out, " "), S(upf(0.25, 5))
end)
case("slot callee", function (it)
  return S(slotf(fns[it % #fns + 1], -0.5, 6)), S(slotf(abs, -10.5, 6))
end)
case("call-site callee", function (it)
  return S(callf(floor, fns[it % #fns + 1], 0.5, 8, it % 5))
end)

-- dead slots: what the call left above it, read from a metamethod after
-- the loop (a later call makes those slots part of the frame)
local trig = setmetatable({}, {__index = function (t, k)
  local out = {}
  for i = 1, 10 do  -- (the slots above are cleared when the GC runs)
    local n, v = debug.getlocal(2, i)
    if not n then break end
    if (n ~= "(temporary)" or stripped()) then out[#out + 1] = n .. "=" .. S(v) end
  end
  return table.concat(out, " ")
end})
local function g (...) return select("#", ...) end
local calls = {
  floorf = "floor(x + 0.5)", floori = "floor(i)", sqrtf = "sqrt(x)",
  sqrti = "sqrt(i)", absi = "abs(i - 9)", absf = "abs(x - 9)",
}
local names = {}
for k in pairs(calls) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  local f = assert(load(([[
    local trig, g, floor, sqrt, abs = ...
    return function (x, n)
      do local a, b, c, d, e, f, g, h = "S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8" end
      local r = 0
      for i = 1, n do r = %s end
      local s = trig.x
      return s, g(1, 2, 3, 4, 5, 6, 7, 8, 9)
    end]]):format(calls[k])))(trig, g, floor, sqrt, abs)
  case("deadslots." .. k, function (it) return f(it + 0.25, 5) end)
end

-- a deopt in the loop (table element of another type) with the result of
-- a builtin live, seen by an error handler
local function hnd (m)
  local out = {tostring(m)}
  for i = 1, 20 do
    local n, v = debug.getlocal(2, i)
    if not n then break end
    if (n ~= "(temporary)" or stripped()) then out[#out + 1] = n .. "=" .. S(v) end
  end
  return table.concat(out, " ")
end
local function dl (t, n)
  local r, s = 0, 0.0
  for i = 1, n do
    r = floor(t[i] * 0.5)
    s = s + sqrt(r) + abs(-r)
  end
  return r, s
end
local tt = {}
for i = 1, 10 do tt[i] = i + 0.5 end
case("deopt", function (it)
  tt[7] = (it % 3 == 0) and "x" or (it % 3 == 1) and 7 or 7.5
  return xpcall(dl, hnd, tt, 10)
end)

-- many live values: builtins with slot-homed operands and results
local function wide (n)
  local a, b, c, d, e, f, g2, h = 1, 2, 3, 4, 5, 6, 7, 8
  local p, q, u, v, w, x, y, z = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5
  for i = 1, n do
    a = floor(p * i) + b; b = abs(c - i) + d; c = floor(q) + e; d = abs(f - g2)
    e = floor(h * 1.5); f = a + b; g2 = c + d; h = e + f
    p = sqrt(q + i); q = abs(u - x); u = sqrt(v) + w; v = abs(-x) + y
    w = floor(z) + 0.5; x = p + q; y = u + v; z = w + x
  end
  return a, b, c, d, e, f, g2, h, p, q, u, v, w, x, y, z
end
case("wide", function (it) return S(select(it % 16 + 1, wide(10))) end)
case("wide all", function () return table.concat({wide(5)}, " ") end)
