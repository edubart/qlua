-- tier 2: loop nests (integer for loops inside a region, entered at the
-- outer FORPREP too) with typed field access, math.sqrt on registers and
-- more float locals than registers (spilled); types change between calls
-- and mid-loop: fields become nil, strings or ints, metatables appear,
-- tables are rehashed, two tables alternate at one site, math.sqrt and
-- the 'math' table are replaced, the step of an inner loop is zero or a
-- float, debug.setlocal changes the control variable, hooks are set from
-- inside the nest, coroutines yield in call-outs, errors with handlers
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
local sqrt = math.sqrt
local MATH = math

local function mkb(n, f)
  local bs = {}
  for i = 1, n do
    bs[i] = {x = f(i), y = f(i) * 0.5, z = f(i) - 1, vx = 0.1 * i, vy = 0, vz = -0.5, mass = i + 0.5}
  end
  return bs
end

local hookf = nil   -- called from inside the inner loop (a call-out)
local function H(i, j) if hookf then return hookf(i, j) end return 0 end

-- the nbody advance() shape, plus a call-out every inner iteration when
-- 'withcall' is set
local function advance(bs, n, dt, withcall)
  for i = 1, n do
    local bi = bs[i]
    local bix, biy, biz, bimass = bi.x, bi.y, bi.z, bi.mass
    local bivx, bivy, bivz = bi.vx, bi.vy, bi.vz
    for j = i + 1, n do
      local bj = bs[j]
      local dx, dy, dz = bix - bj.x, biy - bj.y, biz - bj.z
      local d2 = dx * dx + dy * dy + dz * dz
      local mag = sqrt(d2)
      mag = dt / (mag * d2)
      local bm = bj.mass * mag
      bivx = bivx - (dx * bm)
      bivy = bivy - (dy * bm)
      bivz = bivz - (dz * bm)
      bm = bimass * mag
      bj.vx = bj.vx + (dx * bm)
      bj.vy = bj.vy + (dy * bm)
      bj.vz = bj.vz + (dz * bm)
      if withcall then H(i, j) end
    end
    bi.vx = bivx
    bi.vy = bivy
    bi.vz = bivz
    bi.x = bix + dt * bivx
    bi.y = biy + dt * bivy
    bi.z = biz + dt * bivz
  end
end

local function dump(bs)
  local t = {}
  for i = 1, #bs do
    local b = bs[i]
    if type(b) ~= "table" then t[#t+1] = tostring(b) goto skip end
    t[#t+1] = string.format("%s:%s:%s:%s", tostring(b.x), tostring(b.vx), tostring(b.vy), tostring(rawget(b, "mass")))
    ::skip::
  end
  return table.concat(t, " ")
end

-- 1. plain runs, float and integer positions
for rep = 1, 2 do
  local bs = mkb(6, function (i) return i * 1.25 end)
  for k = 1, 300 do advance(bs, 6, 0.01) end
  P("plain", rep, dump(bs))
  local bi = mkb(5, function (i) return i end)  -- integer x, y
  for k = 1, 300 do advance(bi, 5, 0.01) end
  P("ints", rep, dump(bi))
end

-- 2. mid-loop changes from a call-out in the inner loop
local function phase(name, f, n)
  local bs = mkb(n or 6, function (i) return i * 0.75 end)
  local cnt = 0
  hookf = function (i, j) cnt = cnt + 1; return f(bs, i, j, cnt) end
  local ok, err = pcall(function ()
    for k = 1, 200 do advance(bs, n or 6, 0.01, true) end
  end)
  hookf = nil
  P(name, ok, ok or tostring(err):gsub("^.-:%d+: ", ""), dump(bs))
end

phase("tonil", function (bs, i, j, c) if c == 500 then bs[3].mass = nil end end)
phase("tostr", function (bs, i, j, c) if c == 400 then bs[2].x = "7" end end)
phase("toint", function (bs, i, j, c) if c % 97 == 0 then bs[j].vx = 3 end end)
phase("mt", function (bs, i, j, c)
  if c == 300 then
    local b = bs[4]; local m = b.mass; b.mass = nil
    setmetatable(b, {__index = function (t, k) return m end,
                     __newindex = function (t, k, v) rawset(t, k, v) end})
  end
end)
phase("rehash", function (bs, i, j, c)
  if c % 50 == 0 then local b = bs[j]; for k = 1, 20 do b["k" .. c .. "_" .. k] = k end end
  if c % 75 == 0 then local b = bs[j]; for k in pairs(b) do if type(k) == "string" and k:sub(1, 1) == "k" then b[k] = nil end end end
end)
phase("swap", function (bs, i, j, c)
  if c % 13 == 0 then bs[j], bs[i] = bs[i], bs[j] end
end)
phase("alias", function (bs, i, j, c)  -- two slots holding the same table
  if c == 100 then bs[5] = bs[2] end
end)
phase("sqrt", function (bs, i, j, c)
  if c == 300 then sqrt = function (x) return x * 0.5 end end
  if c == 600 then sqrt = math.sqrt end
  if c == 700 then sqrt = math.abs end
  if c == 800 then sqrt = math.sqrt end
end)
phase("mathrepl", function (bs, i, j, c)
  if c == 200 then math = {sqrt = function () return 1 end} end
  if c == 400 then math = MATH end
end)
phase("negnan", function (bs, i, j, c)
  if c == 150 then bs[j].x = bs[i].x end          -- d2 = 0: inf / nan
  if c == 250 then bs[j].y = 0/0 end
end)
phase("notable", function (bs, i, j, c) if c == 333 then bs[4] = 12 end end)
phase("err", function (bs, i, j, c) if c == 444 then error("boom " .. i .. " " .. j) end end)
sqrt = math.sqrt

-- 3. inner loop bounds: skipped, negative and zero steps, float bounds,
-- near maxinteger; the step variable changes between calls
local function nest(n, lo, hi, st, f)
  local s, cnt = 0.5, 0
  for i = 1, n do
    local x = i * 0.5
    for j = lo + i % 3, hi, st do
      s = s + x * j
      cnt = cnt + 1
      if f then f(j) end
    end
    s = s - x
  end
  return s, cnt
end
for _, a in ipairs{{1, 0, 1}, {1, 9, 1}, {0, 9, 2}, {20, 0, -1}, {20, -5, -3},
                   {0, 9, 0}, {0, 9, 0.5}, {0.5, 9, 1}, {0, 9.5, 1},
                   {math.maxinteger - 30, math.maxinteger, 7},
                   {math.mininteger + 30, math.mininteger, -9}, {1, 4, 1}} do
  for k = 1, 3 do
    P("bounds", a[1], a[2], a[3], pcall(nest, 40, a[1], a[2], a[3]))
  end
end

-- 4. debug.setlocal on the control variable and the counter from inside
-- the inner loop
local function setter(j)
  if j == 5 then
    local idx = 1
    while true do
      local name = debug.getlocal(3, idx)
      if not name then break end
      if name == "j" then debug.setlocal(3, idx, 7) end
      idx = idx + 1
    end
  end
end
for k = 1, 4 do P("setlocal", pcall(nest, 30, 0, 9, 1, setter)) end

-- 5. hooks set from inside the nest: a count hook that reads locals
local function hooked()
  local seen = 0
  local function f(j)
    if j == 3 and seen == 0 then
      seen = 1
      debug.sethook(function ()
        seen = seen + 1
        local _, v = debug.getlocal(2, 1)
        if seen == 50 then debug.sethook() end
      end, "", 7)
    end
  end
  local r1, r2 = nest(60, 0, 20, 1, f)
  debug.sethook()
  return r1, r2, seen
end
for k = 1, 3 do P("hook", hooked()) end

-- 6. coroutines yielding in a call-out of the nest
local function cnest(n)
  local s = 0.25
  for i = 1, n do
    local x = i * 1.5
    for j = 1, i do
      s = s + x / j
      if j % 3 == 0 then coroutine.yield(s) end
    end
  end
  return s
end
for k = 1, 3 do
  local co = coroutine.create(cnest)
  local ok, last = coroutine.resume(co, 30)
  local nn = 0
  while coroutine.status(co) == "suspended" and nn < 1000 do
    ok, last = coroutine.resume(co)
    nn = nn + 1
  end
  P("co", last, nn)
end

-- 7. errors inside call-outs of the nest with a handler reading locals
local function enest(n, bad)
  local acc = 0.5
  for i = 1, n do
    local w = i + 0.25
    for j = 1, 5 do
      acc = acc + w * j
      if i == bad and j == 3 then local t = nil; acc = acc + t.x end
    end
  end
  return acc
end
for k = 1, 4 do
  P("xpcall", xpcall(enest, function (m)
    local vals = {}
    for lv = 2, 3 do
      local idx = 1
      while true do
        local name, v = debug.getlocal(lv, idx)
        if not name then break end
        if name == "acc" or name == "w" or name == "j" or name == "i" then vals[#vals+1] = name .. "=" .. tostring(v) end
        idx = idx + 1
      end
    end
    return tostring(m):gsub("^.-:%d+: ", "") .. " " .. table.concat(vals, " ")
  end, 40, k * 7))
end

-- 8. many float locals in a nest (spilled), integer loop variables used as
-- floats, a three-deep nest
local function wide(n)
  local a1, a2, a3, a4, a5, a6, a7, a8, a9 = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5
  local k1, k2, k3, k4, k5, k6 = 1, 2, 3, 4, 5, 6
  for i = 1, n do
    for j = 1, 4 do
      for m = j, 3 do
        a1 = a1 + a2 * 0.5 - j; a2 = a2 * 0.75 + a3; a3 = a3 - a4 / (m + 1)
        a4 = a4 + a5 * 0.125; a5 = a5 - a6 + a7; a6 = a6 * 0.5 + a8 - a9
        a7 = a7 + 1; a8 = a8 - 0.5; a9 = a9 * 0.99
        k1 = k1 + k2 * m; k2 = (k2 + k3) % 1000; k3 = k3 ~ k4; k4 = k4 + i
        k5 = k5 * 3 % 997; k6 = k6 + k1 - k5
      end
    end
  end
  return a1, a2, a3, a4, a5, a6, a7, a8, a9, k1, k2, k3, k4, k5, k6
end
for k = 1, 4 do P("wide", wide(20 + k)) end

-- 9. entry at the FORPREP: the accumulator is an integer before the loop
-- and a float after one iteration; a parameter changes type between calls
local function acc(x, n, k)
  local a = 0
  for i = 1, n do a = a + x[i] * k end
  return a
end
local xs = {}
for i = 1, 50 do xs[i] = i * 0.5 end
local xi = {}
for i = 1, 50 do xi[i] = i end
local s9 = {}
for k = 1, 300 do
  local kk = (k % 3 == 0) and 2 or (k % 3 == 1) and 0.5 or 3
  local r = acc(k % 5 == 0 and xi or xs, 50, kk)
  if k % 25 == 0 then s9[#s9+1] = tostring(r) .. ":" .. math.type(r) end
end
P("entry", table.concat(s9, " "))

print(table.concat(out, "\n"))
