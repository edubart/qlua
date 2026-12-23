-- tier 2: items in the hash part, as t[0] and t[-1], by typed loads and stores
-- (HITEM in ljit_s_tm.c, FB_HASH in ljit_r_tr.c; points t2.hash.*)
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "table" or tostring(t[i]) end
  print(table.concat(t, " "))
end
local function warm(src, n, ...)
  local f = load(src, "=f")()
  for _ = 1, n do f(...) end
  return f
end
local function zero(n, x, k)            -- items 0 to n
  local t = {}
  for i = 1, n do t[i] = i * k + x end
  t[0] = x
  return t
end

local LOAD = [[
return function (t, a, b) local s = 0.0
  for q = 1, 2 do for i = a, b do s = s * 0.5 + t[i] end end
  return s end]]
local STORE = [[
return function (t, a, b, x) local s = x
  for q = 1, 2 do for i = a, b do t[i] = s; s = s + 1.0 end end
  return s end]]
local BOTH = [[
return function (t, a, b) local s = 0.0
  for q = 1, 3 do for i = a, b do local u = t; t[i] = t[i] * 0.5 + 1.0; s = s + u[i]; u[i] = s end end
  return s end]]
local ROWS = [[
return function (t, a, b) local s = 0.0
  for q = 1, 2 do for i = a, b do s = s + t[i][0] * t[i][1]; t[i][0] = s end end
  return s end]]
local INTS = [[
return function (t, a, b) local s = 0
  for q = 1, 2 do for i = a, b do s = s ~ t[i] + 1; t[i] = s % 1000 end end
  return s end]]

for _, n in ipairs{3, 40} do
  local f = warm(LOAD, 600, zero(8, 0.5, 1), 0, 8)
  show(f(zero(8, 0.5, 1), 0, 8))
  for _, x in ipairs{7, "7", true, {}} do         -- another type there (t2.hash.tag)
    local t = zero(8, 0.5, 1); t[0] = x; show(pcall(f, t, 0, 8))
    t = zero(8, 0.5, 1); t[3] = x; show(pcall(f, t, 0, 8))
  end
  local t = zero(8, 0.5, 1); t[0] = nil; show(pcall(f, t, 0, 8))
  show(pcall(f, setmetatable(t, {__index = function (_, i) return i - 1.5 end}), 0, 8))
  show(pcall(f, setmetatable(t, {__index = function (_, i) return i - 1.5 end}), -3, 8))
  t = {}; for i = 8, -4, -1 do t[i] = i + 0.25 end; show(f(t, -4, 8)); show(pcall(f, t, -5, 8))
end

do                                                -- stores (t2.hash.empty)
  local f = warm(STORE, 600, zero(8, 0.5, 1), 0, 8, 1.5)
  local t = zero(8, 0.5, 1)
  show(f(t, 0, 8, 2.5)); for i = 0, 8 do io.write(tostring(t[i]), " ") end print()
  for _, how in ipairs{"nil", "none"} do
    local log = {}
    t = zero(8, 0.5, 1)
    if how == "nil" then t[0] = nil else t = {1.5, 2.5, 3.5, 4.5, x = 1} end
    setmetatable(t, {__newindex = function (t, k, v) log[#log + 1] = k; if #log > 3 then rawset(t, k, v) end end})
    show(f(t, 0, 4, 2.5)); show(#log, log[1], log[2], t[0], t[1], t[4])
    show(f(t, 0, 4, 2.5)); show(#log, log[1], log[2], t[0], t[1], t[4])
    show(f(t, -2, 4, 2.5)); show(#log, t[-2], t[-1], t[0], t[1], t[4])
  end
  show(pcall(f, 7, 0, 3, 1.5))
end

do                                                -- an item just read is not in the array
  local f = warm(BOTH, 600, zero(8, 0.5, 1), 0, 8)
  local t = zero(8, 0.5, 1)
  show(f(t, 0, 8)); for i = 0, 8 do io.write(tostring(t[i]), " ") end print()
  local g = warm(ROWS, 600, {{[0] = 0.5, 1.5}, {[0] = 0.25, 2.5}}, 1, 2)
  t = {{[0] = 0.5, 1.5}, {[0] = 0.25, 2.5}, {[0] = 1.0, 2.0}}
  show(g(t, 1, 3)); show(t[1][0], t[2][0], t[3][0], t[1][1])
  local h = warm(INTS, 600, {[0] = 5, 6, 7, 8}, 0, 3)
  t = {[0] = 5, 6, 7, 8}
  show(h(t, 0, 3)); show(t[0], t[1], t[2], t[3])
  t = {[0] = 5, 6, 7.0, 8}; show(h(t, 0, 3)); t = {[0] = 5.5, 6, 7, 8}; show(pcall(h, t, 0, 3))
end

-- integers among floats
local MIX = [[
return function (t, u) local s = 0
  for q = 1, 2 do for i = 1, #t do s = s + t[i] * 0.5 + t[i] + (u[i] or 0); u[i] = t[i] end end
  return s end]]
do
  local t = {}; for i = 1, 60 do t[i] = i % 7 == 0 and i or i + 0.5 end
  local u = {}
  local f = warm(MIX, 40, t, u)
  show(f(t, u)); show(math.type(u[7]), math.type(u[8]), u[7], u[8])
  for i = 1, 60 do t[i] = i end; show(f(t, u)); show(math.type(u[7]), u[7])
end
