-- Integer keys in the HASH part read by GETTABLE/GETI and overwritten by
-- SETTABLE/SETI (ljit_s_table.c t_hgetint: 'getintfromhash' inline).
-- Every result is printed.
-- Mutants: t1.hashint.keytag (a float key whose bits equal the integer
-- key would match), t1.hashint.nonempty (a removed key would read nil
-- instead of running __index), t1.hashint.nomt (an absent key would read
-- nil instead of running __index), t1.hashint.setnonempty (a removed key
-- would be stored without running __newindex).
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

for i = 1, 60 do
  log = {}
  print(i, run(i))
end
