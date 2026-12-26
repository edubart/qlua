local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- stores of any value in regions of the value compiler (ljit_v_table.c: 'vassign')
local function show (v) return type(v) == "table" and "{" .. show(v.x) .. "}" or
  type(v) == "function" and "f" or tostring(v) end

-- points t2.val.barrier, t2.val.baru: the collector must hear of an object that
-- a marked one gets; small steps of it between the calls
local function make ()
  local up = {x = 0}
  return function (o, l, n)
    for i = 1, n do o.a = {x = i}; l[2] = {x = n + i}; up = {x = -i} end
  end, function () return up.x end
end
do
  local f, up = make()
  local bad, o, l = 0, {a = {x = 0}}, {1, {x = 1}, 3}
  collectgarbage(); collectgarbage("stop")
  for turn = 1, 2000 do
    pcall(f, o, l, 7)
    collectgarbage("step", 0)
    local junk = {x = "a"}                -- (takes the place of what was freed)
    if o.a.x ~= 7 or l[2].x ~= 14 or up() ~= -7 or junk.x ~= "a" then bad = bad + 1 end
  end
  collectgarbage("restart")
  print("barrier", bad)
end

-- each type over each other one
local function set1 (o, l, v)
  for i = 1, 5 do o.x = v; o.y = v; o.s = v; o.b = v; o.t = v; l[1] = v; l[2] = v; l[4] = v end
end
do
  local vals = {1, 2.5, "s", ("l"):rep(45), true, false, print, case, {x = 5}}
  for k = 1, #vals do
    local v, r = vals[k], {}
    for j = 1, #vals do
      local w = vals[j]
      local o, l = {x = w, y = w, s = w, b = w, t = w}, {w, w, w, w}
      pcall(set1, o, l, v)
      for _, x in ipairs{o.x, o.y, o.s, o.b, o.t, l[1], l[2], l[4]} do r[#r + 1] = show(x) end
    end
    print("types", k, #r, table.concat(r, " ", 1, 8), table.concat(r, " ", #r - 7))
  end
end
case("types change", function (it)
  local o, s = {x = 1, y = 0}, 0
  for i = 1, 30 do
    o.x = o.x + 0.5
    if i == 10 then o.y = "7" elseif i == 20 then o.y = nil elseif i == 25 then o.y = 3 end
    s = s + (o.y and o.y + i or 0)
    if i % 9 == 0 then o.x = 1 end
  end
  return o.x, o.y, s
end)
-- a field that has no value: what it gets is what a metatable says
case("nil", function (it)
  local o, s = {x = 1, y = 2}, 0
  for i = 1, 20 do o.y = nil; if o.y == nil then s = s + 1 end; o.y = i end
  local log = {}
  local p = setmetatable({x = 1, y = 2}, {__newindex = function (t, k, v) log[#log + 1] = v end,
                                          __index = function () return 100 end})
  p.y = nil
  for i = 1, 20 do p.y = i; s = s + p.y end
  return o.y, s, #log, rawget(p, "y")
end)
-- strings of both kinds, one after the other
case("strings", function (it)
  local a, b, o, s = "short", ("long"):rep(20), {v = "x"}, 0
  for i = 1, 24 do
    o.v = i % 3 == 0 and b or a
    if o.v == a then s = s + 1 end
  end
  local t = {}; t[o.v] = 1
  return s, #o.v, t[b]
end)
case("booleans", function (it)
  local o, s = {v = false, w = true}, 0
  for i = 1, 24 do
    local b = i % 3 == 0
    o.v = b; o.w = not o.v
    if o.v then s = s + i end; if o.w then s = s + 100 end
  end
  return o.v, o.w, s
end)
do   -- point t2.val.watch: a method that is replaced in a loop is found at once
  local C = {}; C.__index = C
  function C.get (o) return o.x end
  local fs = {C.get, function (o) return -o.x end}
  local o = setmetatable({x = 3}, C)
  local function set (f, n) for i = 1, n do C.get = f end end
  local function call (n)
    local s = 0
    for i = 1, n do
      s = s * 2 % 1000003 + o:get()
      if i % 8 == 0 then pcall(set, fs[i // 8 % 2 + 1], 4) end
    end
    return s
  end
  local r = {}
  for turn = 1, 5 do r[turn] = call(400) end
  print("watch", table.concat(r, " "))
end
