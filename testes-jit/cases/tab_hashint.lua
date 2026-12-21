-- Integer keys in the HASH part read by GETTABLE/GETI and overwritten by
-- SETTABLE/SETI: sparse keys, float/int shared chains, removed and absent
-- keys with __index/__newindex.  Every result is printed.  (The inline
-- hash-part path 'hashint', reverted in round R2, is back since round R7:
-- switch -DJIT_ABL_NOHASHINT.)
local fbits = string.unpack("<i8", string.pack("<d", 2.5))

local log = {}
local mt = {
  __index = function (_, k) return "idx" .. tostring(k) end,
  __newindex = function (t, k, v) log[#log + 1] = k; rawset(t, k, v) end,
}

local function run(i)
  local r = {}
  -- sparse table: every key in the hash part
  local s = {[3] = "a", [100] = "b", [-7] = "c", [1 << 40] = "d",
             [math.mininteger] = "e"}
  r[#r + 1] = tostring(s[3]) .. tostring(s[100]) .. tostring(s[-7]) ..
              tostring(s[1 << 40]) .. tostring(s[math.mininteger]) ..
              tostring(s[4]) .. tostring(s[i])
  s[100] = i; s[-7] = nil; s[1 << 40] = i * 2
  r[#r + 1] = tostring(s[100]) .. tostring(s[-7]) .. tostring(s[1 << 40])
  -- float and integer keys sharing one chain (one or two nodes)
  local f = {[2.5] = "float", [7] = "int"}
  r[#r + 1] = tostring(f[fbits]) .. tostring(f[7]) .. tostring(f[2.5])
  f[fbits] = nil  -- absent: generic path, no key created
  r[#r + 1] = tostring(f[fbits]) .. tostring(f[2.5])
  -- queue: keys move past the array part
  local q = {first = 1, last = 0, items = {}}
  for k = 1, 20 do q.last = q.last + 1; q.items[q.last] = k * i end
  local sum = 0
  for _ = 1, 15 do
    local v = q.items[q.first]; q.items[q.first] = nil
    q.first = q.first + 1; sum = sum + v
  end
  for k = 1, 10 do q.last = q.last + 1; q.items[q.last] = k end
  for _ = 1, 15 do
    local v = q.items[q.first]; q.items[q.first] = nil
    q.first = q.first + 1; sum = sum + v
  end
  r[#r + 1] = sum .. " " .. tostring(q.items[q.first]) ..
              tostring(q.items[q.first - 1])
  -- metatables: absent and removed keys run __index / __newindex
  local m = setmetatable({}, mt)
  rawset(m, 50, "x"); rawset(m, 51, "y"); rawset(m, 52, "z")
  r[#r + 1] = tostring(m[50]) .. tostring(m[53]) .. tostring(m[i + 1000])
  m[51] = nil  -- present: plain store, no __newindex
  r[#r + 1] = tostring(m[51]) .. tostring(rawget(m, 51))
  m[51] = i    -- removed key: __newindex runs
  m[50] = -i   -- present: plain store
  r[#r + 1] = tostring(m[51]) .. " " .. tostring(m[50]) .. " " ..
              table.concat(log, ",")
  -- GETI/SETI with constant keys in the hash part
  local g = {[5] = "five"}
  g[5] = g[5] .. i
  r[#r + 1] = g[5] .. tostring(g[6])
  -- a collectable value stored into an old table (barrier)
  s[3] = {i}
  r[#r + 1] = tostring(s[3][1])
  return table.concat(r, " | ")
end

-- keys of every size, floats with an integer value, keys moving
-- between the array and the hash part, nil stores, metamethods added
-- in the middle of a loop, weak values; then pairs order (integer keys
-- only: their hash is not seeded), '#' of tables without holes and the
-- memory count (a delta, with the collector stopped) against stock
local function run2 (i)
  local r = {}
  local mi, ma = math.mininteger, math.maxinteger
  local t = {}
  local keys = {0, -1, -2, mi, ma, ma - 1, 1 << 31, (1 << 31) - 1, -(1 << 31), 1 << 62, 97, 3}
  for k, key in ipairs(keys) do t[key] = k * i end
  local o = {}
  for k, key in ipairs(keys) do o[#o + 1] = tostring(t[key]) end
  for k, key in ipairs(keys) do t[key] = t[key] + 1 end
  for k, key in ipairs(keys) do o[#o + 1] = tostring(t[key]) end
  t[0] = nil; t[mi] = nil
  o[#o + 1] = tostring(t[0]) .. tostring(t[mi]) .. tostring(t[ma])
  r[#r + 1] = table.concat(o, ",")
  -- floats with an integer value as keys: the same keys as the integers
  local f = {}
  f[2.0] = "a"; f[-0.0] = "z"; f[2^53] = "big"; f[100.0] = 1
  f[100] = f[100] + i; f[2] = f[2.0] .. "b"
  r[#r + 1] = tostring(f[2]) .. tostring(f[0]) .. tostring(f[2^53 | 0]) ..
              tostring(f[100.0]) .. tostring(math.type(next({[3.0] = 1})))
  -- grow: keys first in the hash part, then moved into the array part
  local g = {}
  for k = 8, 1, -1 do g[k] = k end
  local sg = 0
  for k = 1, 8 do sg = sg + g[k]; g[k] = g[k] * 2 end
  for k = 9, 40 do g[k] = k end  -- rehash: the array part grows
  for k = 1, 40 do sg = sg + g[k] end
  for k = 40, 3, -1 do g[k] = nil end
  for k = 1, 10 do g[k + 100] = k end  -- shrink at the next rehash
  for k = 1, 110 do sg = sg + (g[k] or 0) end
  local function border (t) local n = #t; return (n == 0 or t[n] ~= nil) and t[n + 1] == nil end
  r[#r + 1] = sg .. " " .. tostring(border(g))
  -- nil stores into present keys, then the key re-added
  local n = {[10] = 1, [20] = 2, [30] = 3}
  n[20] = nil; n[10] = nil
  r[#r + 1] = tostring(n[10]) .. tostring(n[20]) .. n[30]
  n[20] = "back"; n[10] = false
  r[#r + 1] = tostring(n[10]) .. n[20]
  -- __index / __newindex added and removed in the middle of a loop
  local m, lg = {[100] = 1, [200] = 2}, {}
  for k = 1, 6 do
    if k == 3 then
      setmetatable(m, {__index = function (_, key) return "I" .. key end,
                       __newindex = function (t, key, v) lg[#lg + 1] = key; rawset(t, key, v) end})
    elseif k == 5 then setmetatable(m, nil) end
    lg[#lg + 1] = tostring(m[100 * k])
    m[100 * k] = k
    m[100] = m[100] + 1
  end
  r[#r + 1] = table.concat(lg, ",")
  -- weak values: integer keys in the hash part, values collected
  local w = setmetatable({}, {__mode = "v"})
  local keep = {}
  for k = 1, 20 do
    local v = {k}
    w[k * 1000] = v
    if k % 2 == 0 then keep[#keep + 1] = v end
  end
  collectgarbage()
  local live = 0
  for k = 1, 20 do if w[k * 1000] then live = live + w[k * 1000][1] end end
  for k = 1, 20, 4 do w[k * 1000] = {k} end
  r[#r + 1] = live .. " " .. #keep
  -- pairs order and '#'
  local p = {}
  for k = 1, 30 do p[(k * 37) % 101 + 50] = k end
  for k = 1, 30 do p[(k * 37) % 101 + 50] = p[(k * 37) % 101 + 50] + i end
  local po = {}
  for k, v in pairs(p) do po[#po + 1] = k .. "=" .. v end
  r[#r + 1] = table.concat(po, ",")
  local c = {}
  for k = 12, 1, -1 do c[k] = k end
  for k = 1, 12 do c[k] = c[k] + 1 end
  r[#r + 1] = #c .. " " .. tostring(border(g))
  return table.concat(r, " | ")
end

-- the memory count: stores into present hash-part keys never rehash
local function memdelta ()
  collectgarbage(); collectgarbage("stop")
  local b = collectgarbage("count")
  local t = {}
  for k = 1, 64 do t[k * 3] = k end
  local m1 = collectgarbage("count") - b
  for r = 1, 50 do for k = 1, 64 do t[k * 3] = t[k * 3] + r end end
  for k = 1, 64 do t[k * 3] = nil end
  local m2 = collectgarbage("count") - b
  for k = 1, 64 do t[k * 3] = k end  -- re-added: no growth
  local m3 = collectgarbage("count") - b
  for k = 1, 64 do t[k * 3 + 1] = k end  -- new keys: rehash
  local m4 = collectgarbage("count") - b
  collectgarbage("restart")
  return math.tointeger(m1 * 1024), math.tointeger(m2 * 1024),
         math.tointeger(m3 * 1024), math.tointeger(m4 * 1024)
end

for i = 1, 60 do
  log = {}
  print(i, run(i))
  print(i, run2(i))
end
print("mem", memdelta())
