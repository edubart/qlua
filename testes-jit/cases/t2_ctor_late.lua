-- Tables that get more fields after their constructor: when most of them do, new ones
-- have the keys at once, without values ('latekey', ljit_r_table.c).
-- And a key without a value that a collection made dead comes back to its node ('revive').
local function dump (t)
  local r = {}
  for k, v in pairs(t) do r[#r + 1] = tostring(k) .. "=" .. tostring(v) end
  table.sort(r)
  return table.concat(r, " ")
end

local make = {
  function (i) local o = {}; o.a = i; o.b = i + 1; o.c = i; o.d = 1; o.e = 2; return o end,
  function (i) local o = {x = i}; o.y = i + 1; if i % 3 == 0 then o.z = i end; return o end,
  function (i) local o = {x = i, 7, 8}; o.y = i; o[3] = 9; o.z = i; return o end,
  function (i) local o = {x = i, nil, nil}; o.y = i; o.z = i; o.w = i; o.v = i; return o end,  -- (its array goes)
  function (i) local o = {x = nil, y = i}; o.p = 1; o.q = i; o.x = 3; return o end,  -- 'x' left out
  function (i) local o = {}; o[0.5] = i; o.k = i; o[true] = 1; o.l = 5; return o end,
  function (i) local C = {}; C.__index = C; C.f = i; return setmetatable({g = 1}, C) end,
  function (i) local o = {u = i * 10 + 1, v = function () return i end}; o.w = o.v(); o.v = nil; return o end,
  function (i) local o; o = {u = i, v = function () return o end}; o.v = o.v() == nil; return o end,
}
local bad, sum = 0, 0
for k, new in ipairs(make) do
  local first = {}
  for i = 1, 12 do first[i] = dump(new(i)) end
  for r = 1, 40 do
    for i = 1, 12 do
      local o = new(i)
      if k ~= 7 then
        if dump(o) ~= first[i] then bad = bad + 1; print(k, r, i, dump(o)) end
      else sum = sum + o.f + o.g end
    end
  end
end
print(bad, sum)

-- no value of such a key is seen, and a loop that makes them is right
local function sums (n)
  local s, list = 0, {}
  for i = 1, n do
    local o = {x = i}
    if o.y or o.z then s = s + 1e9 end
    o.y = i * 2; o.z = o.x + o.y
    s = s + o.z
    list[i % 7 + 1] = o
  end
  for _, o in ipairs(list) do s = s + (next(o) and rawlen(o) or 1) + o.x * o.y end
  return s
end
for r = 1, 6 do print(sums(300)) end

-- a collection while a constructor runs, with keys of which some collide
local function pair (i, f)
  local a, b, c, d = "ka" .. i, "kb" .. i * 7, "kc" .. i * 13, "kd" .. i * 29
  return load(([[local f = ...
    return function (x) return {A = x, B = f(), C = x + 1, D = x + 2} end,
           function (o) o.A = nil; o.B = nil; f(); o.A = "a" .. 1; o.B = "b" .. 2 end]])
    :gsub("%f[%w][ABCD]%f[%W]", {A = a, B = b, C = c, D = d}))(f), a, b, c, d
end
collectgarbage("incremental")
local wrong = 0
for i = 1, 30 do
  local on = false
  local new, a, b, c, d = pair(i, function () if on then collectgarbage() end return i end)
  local o
  for r = 1, 60 do on = r % 20 == 0; o = new(r) end
  if o[a] ~= 60 or o[b] ~= i or o[c] ~= 61 or o[d] ~= 62 then wrong = wrong + 1 end
end
print(wrong)

-- loops compiled when the constructors already make those keys
for k, new in ipairs(make) do
  local s = load([[local new, k = ...
    local s = 0
    for i = 1, 200 do
      local o = new(i)
      if k == 5 then s = s + o.x + o.y + o.p + o.q else for n, v in next, o do s = s + #tostring(n) end end
    end
    return s]])(new, k)
  print(k, s)
end

-- a key of the constructor is gone (nil, and the table grew) when the others come
local wrong = 0
for i = 1, 30 do
  local new = load((("return function (i) local o = {X = nil, Y = i}; o.P = 1; o.Q = i; o.X = 3; return o end")
    :gsub("%f[%w][XYPQ]%f[%W]", {X = "x" .. i, Y = "y" .. i * 3, P = "p" .. i * 5, Q = "q" .. i * 9})))()
  for r = 1, 30 do new(r) end
  local s = load([[local new, a, b = ...
    local s = 0
    for i = 1, 200 do local o = new(i); s = s + o[a] + o[b] end
    return s]])(new, "x" .. i, "y" .. i * 3)
  if s ~= 20700 then wrong = wrong + 1 end
end
print(wrong)

-- objects from one place have their fields in the same order, whatever the collector did
local mixed = 0
local function order (t)
  local r = {}
  for k in next, t do r[#r + 1] = k end
  return table.concat(r, " ")
end
for i = 31, 60 do
  local on = false
  local new = pair(i, function () if on then collectgarbage() end return i end)
  for r = 1, 10 do new(r) end
  local o = order(new(1))
  on = true
  if order(new(2)) ~= o then mixed = mixed + 1 end
end
print(mixed)

-- a black table whose dead key comes back with a white string (the 'ltests' build
-- checks the barrier)
collectgarbage("incremental"); collectgarbage("stop")
collectgarbage("param", "stepsize", 50); collectgarbage("param", "stepmul", 100)
local function name (k, i) return "n" .. k .. "_" .. i * 7 end
local function new (i)
  local h, t = {load("local t = ...; t." .. name(3, i) .. " = 5")}, {}
  for _ = 1, 100 do h = {h} end  -- the collector comes to the function late
  for k = 1, 4 do t[name(k, i)] = k end
  t[name(3, i)] = nil
  return h, t
end
local function call (h, t)
  while type(h[1]) == "table" do h = h[1] end
  h[1](t); h[1] = nil
end
local lost = 0
for i = 1, 400 do
  local h, t = new(i)
  for _ = 0, i % 20 do collectgarbage("step", 0) end
  call(h, t); h = nil
  if T then T.checkmemory() end
  collectgarbage("step", 1000000)
  local junk, n = {}, 0
  for k = 1, 60 do junk[k] = "j" .. k .. "_" .. i * 9 end
  for k = 1, 4 do if t[name(k, i)] then n = n + 1 end end
  if n ~= 4 then lost = lost + 1 end
end
print(lost)
