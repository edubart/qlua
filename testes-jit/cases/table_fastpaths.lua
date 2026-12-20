-- M3 table track: inline short-string probes (GETFIELD/SELF/GETTABUP/
-- SETFIELD/SETTABUP), the one-level class lookup, dead keys, array-part
-- fast paths of GETTABLE/GETI/SETTABLE/SETI; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

case("table.field_collisions", function()
  -- many keys in a small hash part: most are off their main position
  local t = {}
  local names = {}
  for i = 1, 40 do names[i] = "k" .. i; t[names[i]] = i end
  local s = 0
  for r = 1, 3 do
    s = s + t.k1 + t.k2 + t.k3 + t.k7 + t.k13 + t.k21 + t.k40
    t.k3 = t.k3 + 1; t.k40 = t.k40 * 2
  end
  return s, t.k3, t.k40, t.nope, rawget(t, "k41")
end)

local Base = {}
Base.__index = Base
function Base.hello(self) return "base " .. tostring(self.v) end
function Base:get() return self.v end
local Derived = setmetatable({}, Base)
Derived.__index = Derived
function Derived:get() return "d" .. tostring(self.v) end

case("table.class_chain", function()
  local b = setmetatable({v = 1}, Base)
  local d = setmetatable({v = 2}, Derived)
  local r = {}
  for i = 1, 3 do
    r[#r + 1] = b:get()           -- one level
    r[#r + 1] = d:get()           -- one level (Derived)
    r[#r + 1] = d:hello()         -- two levels: Derived -> Base
    r[#r + 1] = tostring(d.missing) -- absent through the whole chain
    r[#r + 1] = tostring(b.missing) -- absent, class has no metatable
  end
  return table.concat(r, ",")
end)

case("table.index_changes", function()
  local cls = {x = "cls"}
  local mt = {}
  local o = setmetatable({}, mt)
  local r = {}
  for i = 1, 6 do
    if i == 2 then mt.__index = cls end
    if i == 3 then cls.x = nil end
    if i == 4 then mt.__index = function(t, k) return "fn:" .. k end end
    if i == 5 then mt.__index = setmetatable({}, {__index = function() return "deep" end}) end
    if i == 6 then mt.__index = nil; o.x = "own" end
    r[#r + 1] = tostring(o.x)
  end
  return table.concat(r, ",")
end)

case("table.dead_keys", function()
  local log = {}
  local t = {a = 1, b = 2}
  t.a = nil                     -- dead key: present with no value
  t.a = 10                      -- reuse without __newindex
  local mt = {}
  setmetatable(t, mt)
  t.b = nil
  mt.__newindex = function(tt, k, v) log[#log + 1] = k .. "=" .. tostring(v); rawset(tt, k, v) end
  for i = 1, 2 do
    t.b = i                     -- dead key: must call __newindex once
    t.a = t.a + i               -- live key: no metamethod
  end
  t.b = nil
  mt.__newindex = nil
  t.b = 5                       -- dead key, metatable without __newindex
  return t.a, t.b, table.concat(log, ",")
end)

case("table.globals", function()
  gtp_a = 1
  local s = 0
  for i = 1, 5 do gtp_a = gtp_a + i; s = s + gtp_a end
  gtp_a = nil
  local r = tostring(gtp_a)
  gtp_a = 3
  return s, r, gtp_a
end)

case("table.barrier", function()
  -- stores of young collectables into an old (black) table, field and array
  local old = {f = false, 0, 0}
  collectgarbage(); collectgarbage()
  for i = 1, 200 do
    old.f = {i}
    old[1] = {i + 1}
    old[2] = "s" .. i
    if i % 50 == 0 then collectgarbage("step") end
  end
  collectgarbage()
  return old.f[1], old[1][1], old[2]
end)

case("table.array_bounds", function()
  local t = {10, 20, 30}
  local r = {}
  for i = -1, 5 do r[#r + 1] = tostring(t[i]) end
  r[#r + 1] = tostring(t[1]) .. tostring(t[3])
  t[2] = nil                    -- hole in the array part
  r[#r + 1] = tostring(t[2])
  local log = {}
  setmetatable(t, {__index = function(_, k) return "idx" .. k end,
                   __newindex = function(tt, k, v) log[#log + 1] = k; rawset(tt, k, v) end})
  for i = 1, 4 do r[#r + 1] = tostring(t[i]) end
  t[2] = "x"                    -- hole + __newindex: metamethod
  t[1] = "y"                    -- present: raw
  t[3] = nil                    -- present: raw (becomes a hole)
  t[3] = "z"                    -- hole again: metamethod
  local e = {}
  r[#r + 1] = tostring(e[1]) .. tostring(e[0])
  r[#r + 1] = tostring(rawget(t, 2)) .. tostring(t[1]) .. tostring(t[3])
  return table.concat(r, ","), table.concat(log, ",")
end)

case("table.array_types", function()
  local t = {1, 2.5, "s", true, false}
  local u = {}
  for i = 1, 5 do u[i] = t[i] end
  for i = 1, 5 do u[i + 5] = t[i] end
  u[11] = nil
  local s = {}
  for i = 1, 11 do s[#s + 1] = tostring(u[i]) .. tostring(math.type(u[i])) end
  local ok, err = pcall(function() local n = nil; return n[1] end)
  local ok2, err2 = pcall(function() local n = 5; n[1] = 2 end)
  return table.concat(s, ","), ok, err, ok2, err2
end)
