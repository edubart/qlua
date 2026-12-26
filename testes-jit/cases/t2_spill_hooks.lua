-- tier 2: regions with more integers (> 5) and more floats (> 7)
-- than registers, so that some (slot, type) pairs live typed in their
-- slot.  A count hook in the middle of the loop reads EVERY local
-- (temporaries included) through debug.getlocal and changes every one of
-- them through debug.setlocal (values, and types: int -> float, float ->
-- int, number -> string); deopts in the middle with spilled values of
-- both types; a spilled value that turns float across iterations; a
-- spilled slot that held a string before the loop; a live-in spilled
-- value whose type changes between calls; a coroutine around a region.
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
local function show(v)
  if type(v) == "number" then return math.type(v) .. ":" .. string.format("%.17g", v) end
  if type(v) ~= "string" and type(v) ~= "boolean" and v ~= nil then return type(v) end
  return tostring(v)
end

-- 7 integers and 9 floats live across the back-edge
local function big(n, a, b, c, d, e, f, x, y, z, u, v, w, p, q, r)
  for i = 1, n do
    a = a + i; b = b + a; c = c ~ b; d = d + (c & 1023); e = e - d // 7
    f = f + (e % 13)
    x = x + 0.5; y = y * 1.0001 + x; z = z - y * 0.25; u = u + z / 8
    v = v + u; w = w - v * 0.5; p = p + w; q = q * 0.999 + p; r = r + q - x
    if a > b then f = f + 1 end
    if x < y then r = r - 0.125 end
  end
  return a, b, c, d, e, f, x, y, z, u, v, w, p, q, r
end

-- the hook: on its k-th call, read and rewrite every local of level 2
local hookn, hookk, hookmode
local incoro = false  -- (dead slots of a coroutine's stack above the live
                      -- part depend on when the GC cleared them: masked)
local function hook()
  local info = debug.getinfo(2, "fl")
  if info.func ~= big then return end
  hookn = hookn + 1
  if hookn ~= hookk then return end
  local vals = {}
  for k = 1, 60 do
    local name, val = debug.getlocal(2, k)
    if not name then break end
    vals[#vals + 1] = name .. "=" .. ((incoro and name == "(temporary)") and "?" or show(val))
    if name ~= "(temporary)" and name ~= "(for state)" and name ~= "i" and name ~= "n" then
      local nv
      if math.type(val) == "integer" then
        nv = (hookmode == 1) and val + 0.5 or val + 3
      elseif math.type(val) == "float" then
        nv = (hookmode == 2) and math.floor(val) or val * 0.5
      end
      if hookmode == 3 and name == "w" then nv = "s" end
      if nv ~= nil then debug.setlocal(2, k, nv) end
    end
  end
  P("hook", info.currentline, table.concat(vals, " "))
  debug.sethook()
end

-- (what earlier calls left in the stack is no temporary of 'big')
local function clean ()
  local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16,
        a17, a18, a19, a20, a21, a22, a23, a24, a25, a26, a27, a28, a29, a30,
        a31, a32, a33, a34, a35, a36, a37, a38, a39, a40, a41, a42, a43, a44,
        a45, a46, a47, a48, a49, a50, a51, a52, a53, a54, a55, a56, a57, a58,
        a59, a60
end

for it = 1, 40 do
  local mode = it % 4
  clean()
  hookn, hookk, hookmode = 0, 3 + it % 17, mode
  if it % 5 ~= 0 then debug.sethook(hook, "", 1 + it % 3) end
  P(pcall(big, 8 + it % 5, 1, 2, 3, 4, 5, 6, 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5))
  debug.sethook()
end
for it = 1, 40 do  -- no hooks: the region runs every time
  P(big(it % 9 + 1, it, 2, 3, 4, 5, 6, 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, it + 0.25))
end

-- deopts in the middle (table element of another type, integer division
-- by zero), with spilled ints and floats live; the handler sees them
local function dep(t, n, a, b, c, d, e, f, x, y, z, u, v, w, p, q)
  for i = 1, n do
    a = a + t[i]; b = b + a; c = c + b; d = d + c; e = e + d; f = f + e // (a - 9)
    x = x + 1.5; y = y + x; z = z + y; u = u + z; v = v + u; w = w + v; p = p + w; q = q + p
  end
  return a, b, c, d, e, f, x, y, z, u, v, w, p, q
end
local function handler(m)
  local vals = {}
  for k = 1, 40 do
    local name, v = debug.getlocal(2, k)
    if not name then break end
    if name ~= "(temporary)" then vals[#vals + 1] = name .. "=" .. show(v) end
  end
  return m .. " | " .. table.concat(vals, " ")
end
local ti = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}
local tm = {1, 2, 3, 4.5, 5, 6, 7, 8, 9, 10}
local tz = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}
for it = 1, 30 do
  local t = (it % 3 == 0) and tm or (it % 7 == 0) and {1, 2, "x"} or ti
  P(xpcall(dep, handler, t, 10, 1, 2, 3, 4, 5, 6, 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5))
  P(xpcall(dep, handler, tz, 10, 4, 2, 3, 4, 5, 6, 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5))
end

-- a spilled slot that held a string before the loop (dead at the head:
-- the first def must store the tag too); read after the loop and by a
-- hook at the loop exit
local function strslot(n, k)
  local a, b, c, d, e, f, g = 1, 2, 3, 4, 5, 6, 7
  local s = "str"
  local x = 0.5
  for i = 1, n do
    s = i * k; a = a + s; b = b + a; c = c + b; d = d + c; e = e + d; f = f + e; g = g + f
    x = x + s
  end
  return s, math.type(s), a, b, c, d, e, f, g, x
end
for it = 1, 50 do P(strslot(it % 6 + 1, it)) end

-- a spilled slot whose tag changes inside the body: a string loaded from
-- a table (kept in memory), then an integer (slot-homed: its def must
-- store the tag), seen after the loop and by a deopt's handler
local function retype(n, u, t, k, a, b, c, d, e, f)
  local s
  for i = 1, n do
    s = u[1]
    s = i * k + t[1]
    a = a + s; b = b + a; c = c + b; d = d + c; e = e + d; f = f + e
  end
  return s, math.type(s), a, b, c, d, e, f
end
for it = 1, 50 do
  local u, t = (it == 40) and {"x"} or {"str"}, (it == 40) and {"y"} or {it}
  P(xpcall(retype, handler, it % 5 + 2, u, t, it, 1, 2, 3, 4, 5, 6))
end

-- a read-only (loop-invariant) spilled value whose type changes between
-- calls: int while compiling, then float, then a string (entry check)
local function inv(n, k, a, b, c, d, e, f)
  for i = 1, n do
    a = a + i; b = b + a; c = c + b; d = d + c; e = e + d; f = f + e
    a = a + k
  end
  return a, b, c, d, e, f
end
for it = 1, 60 do
  local k = (it < 30) and it or (it < 45) and it + 0.5 or ((it % 2 == 0) and "7" or 3)
  P(pcall(inv, 6, k, 1, 2, 3, 4, 5, 6))
end

-- a spilled value that turns float across iterations (region: deopt or
-- reject exactly as with registers)
local function turn(n, a, b, c, d, e, f, g)
  for i = 1, n do
    a = a + 1; b = b + a; c = c + b; d = d + c; e = e + d; f = f + e; g = g + f
    if i == 4 then g = g / 2 end
  end
  return a, b, c, d, e, f, g, math.type(g)
end
for it = 1, 40 do P(turn(it % 7 + 1, 1, 2, 3, 4, 5, 6, it)) end

-- coroutines: a region cannot yield (no calls in a region; hooks run
-- after the region exits); the nearest thing: a coroutine whose spilled
-- region runs between yields, and a hook set inside the coroutine
local co = coroutine.wrap(function(n)
  local acc = 0
  for r = 1, 20 do
    local a, b, c, d, e, f = big(n + r % 4, r, 2, 3, 4, 5, 6, 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5)
    acc = acc + a + b
    if r % 5 == 0 then
      hookn, hookk, hookmode = 0, 4, 0
      debug.sethook(hook, "", 2)
    end
    n = coroutine.yield(acc, c, d, e, f)
    debug.sethook()
  end
  return "end", acc
end)
local n = 3
incoro = true
for r = 1, 21 do P(co(n)); n = n % 5 + 2 end
incoro = false

print(table.concat(out, "\n"))
