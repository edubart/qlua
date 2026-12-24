-- tier 2: a way out inside an inlined body (an __index miss)
-- with the caller's temporaries typed in registers in the slots the
-- callee frame overlaps: a deep expression with non-local operands keeps
-- several of them live there.
-- The real call's metamethod dumps the real callee frame and the loop
-- frame, '(temporary)' slots included; caller-side misses after both
-- inlined calls dump the loop frame.  Every value is printed.
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
collectgarbage("stop")
local function show(v)
  local t = math.type(v)
  if t then return t:sub(1,1) .. tostring(v) end
  return type(v)
end
local function dump(level, tag)
  local out = {}
  for i = 1, 250 do
    local n, v = debug.getlocal(level, i)
    if not n then break end
    if (n ~= "(temporary)" or STRIPPED) then out[#out+1] = n .. "=" .. show(v) end
  end
  print(tag, table.concat(out, " "))
end
local mt = {__index = function(t, k) dump(3, "callee" .. tostring(k)); dump(4, "loop" .. tostring(k)); return k * 2 end}
local arr = setmetatable({}, mt)
for i = 1, 300 do if i % 37 ~= 0 then arr[i] = i end end
local mt2 = {__index = function(t, k) dump(3, "caller" .. tostring(k)); return 7 end}
local brr = setmetatable({}, mt2)
for i = 1, 300 do if i % 29 ~= 0 then brr[i] = i + 1 end end
local abs = math.abs
local function f(t, i, x)
  local a = t[i] * 3
  local b = a + x
  local c = b * 0.25
  local d = c - a
  local e = d * 0.5
  return e - c
end
local function g(x, y)
  local p = x * y
  local q = p + 1.5
  return q * 2
end
local function loop(n)
  local s, z = 0.0, 0.0
  for i = 1, n do
    local dz = (i+1)*((i+2)*((i+3)*((i+4)*((i+5)*((i+6)*((i+7)*(i+8)))))))
    z = abs(s) * 0.5 + (dz % 1000) * 0.01
    local u = f(arr, i, z)
    local w = g(u, i)
    s = s * 0.5 + w * 1e-3 + brr[i]
  end
  return s, z
end
for r = 1, 3 do print(loop(300)) end
