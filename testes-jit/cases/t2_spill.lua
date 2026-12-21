-- tier 2: more numeric values than registers (spilled pairs live typed in
-- memory): ints (> 5) and floats (> 7) with types changing between calls
-- and mid-loop, spilled divisors, compares, table keys/values, call-outs
-- that rewrite spilled locals with debug.setlocal, and deopts
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end

-- 9 integers (with a mod/idiv on a spilled divisor)
local function ints(n, a, b, c, d, e, f, g)
  local s = 0
  for i = 1, n do
    a = a + i; b = b ~ a; c = c + b % 7; d = d - c // 3
    e = e + (d & 255); f = f + e * 3; g = g + (f >> 2)
    s = s + a + b + c + d + e + f + g
    if g % 5 == 0 then s = s - g // (e ~ e | 1) end
    s = s + a % (b | 1) + c // (d | 1)
    if a > b and c < d then s = s + 1 end
    if e <= f then s = s - 1 end
  end
  return s, a, b, c, d, e, f, g
end

-- 12 floats (nbody-like)
local function flts(n, x, y, z, vx, vy, vz, m)
  local e = 0.0
  for i = 1, n do
    local dx, dy, dz = x - vx, y - vy, z - vz
    local d2 = dx * dx + dy * dy + dz * dz
    local mag = m / (d2 * d2 + 1.0)
    vx = vx - dx * mag; vy = vy - dy * mag; vz = vz - dz * mag
    x = x + vx * 0.01; y = y + vy * 0.01; z = z + vz * 0.01
    e = e + d2 * mag - i
    if d2 < mag then e = e + 1 end
    if x > y then e = e - 0.5 end
  end
  return e, x, y, z, vx, vy, vz
end

-- a value that turns from integer to float mid-loop (spilled or not)
local function mixed(n, a, b, c, d, e, f, g, h)
  for i = 1, n do
    a = a + 1; b = b + a; c = c + b; d = d + c; e = e + d
    f = f + e; g = g + f; h = h + g
    if i == 3 then h = h + 0.5 end
    if i == 5 then a = a / 2 end
  end
  return a, b, c, d, e, f, g, h
end

-- spilled array keys and values, table deopts
local function arr(t, n, a, b, c, d, e, f)
  for i = 1, n do
    a = a + 1; b = b + 2; c = c + 3; d = d + 4; e = e + 5; f = f + 6
    t[(i % 4) + 1] = a + b + c
    local k = (d % 4) + 1
    t[k] = t[k] + e - f
    a = a + t[(e % 4) + 1]
  end
  return a, b, c, d, e, f, t[1], t[2], t[3], t[4]
end

-- a call-out in the loop rewrites spilled locals through the debug API
local function poke(v)
  local k = 1
  while true do
    local name = debug.getlocal(2, k)
    if not name then break end
    if name == "f" then debug.setlocal(2, k, v) end
    k = k + 1
  end
end
local function dbg(n, a, b, c, d, e, f, g, v)
  for i = 1, n do
    a = a + 1; b = b + a; c = c + b; d = d + c; e = e + d; f = f + e; g = g + f
    if i == 2 then poke(v) end
  end
  return a, b, c, d, e, f, g
end

local ivals = {1, 2, 3, -7, 1000, math.maxinteger, math.mininteger, 0}
local fvals = {0.5, 1.5, -2.25, 3.0, 1e10, -0.0}
for it = 1, 60 do
  local i1, i2 = ivals[it % #ivals + 1], ivals[(it * 3) % #ivals + 1]
  local f1, f2 = fvals[it % #fvals + 1], fvals[(it * 5) % #fvals + 1]
  -- types change between calls: ints, then floats, then mixed
  local a = (it < 20) and i1 or (it < 40) and f1 or ((it % 2 == 0) and i1 or f2)
  P(pcall(ints, (it % 7) + 2, i1, i2, 3, 4, it, 6, 7))
  P(pcall(ints, 4, a, i2, 3, 4, 5, 6, 7))
  P(flts((it % 6) + 3, f1, f2, 1.0, 0.5, 0.25, 0.125, 1.0 + it))
  P(flts(5, a, f2, 1.0, 0.5, 0.25, 0.125, 2.0))
  P(pcall(mixed, (it % 8) + 1, i1, 2, 3, 4, 5, 6, 7, (it > 30) and 1.5 or 8))
  local t = (it % 10 == 0) and {1, 2, 3} or {1, 2.5, 3, 4}
  P(pcall(arr, t, (it % 5) + 3, 1, 2, 3, it, 5, a))
  P(pcall(dbg, 4, 1, 2, 3, 4, 5, 6, 7, (it % 3 == 0) and 0.5 or (it % 3 == 1) and "s" or 100))
end
-- a region disabled by deopts (its entry types change for good) is
-- compiled again from later frames; the inlined callee is replaced too
local G = function(x, y) return x + y * 2 end
local function phase(n, t, a)
  local s = a
  for i = 1, n do s = s + t[i] * G(i, a) end
  return s
end
local ti, tf = {1, 2, 3, 4, 5, 6, 7, 8}, {0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5}
for r = 1, 450 do
  local ph = (r // 90) % 3
  if r == 200 then G = load("return function(x, y) return x - y end")(); collectgarbage() end
  if ph == 0 then out[#out + 1] = tostring(phase(8, ti, r))
  elseif ph == 1 then out[#out + 1] = tostring(phase(8, tf, r + 0.25))
  else out[#out + 1] = tostring(phase(8, (r % 2 == 0) and ti or tf, r)) end
end
P(pcall(ints, 5, 1, 2, 3, 4, 5, 6, nil))
P(pcall(flts, 5, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, "x"))
print(table.concat(out, "\n"))
