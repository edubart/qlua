-- M12 table audit: GC barriers of fast table stores (old tables, generational
-- and incremental), weak tables, finalizers writing tables during a loop,
-- dead keys revived by fast stores.
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, " ") end
local check = (T and T.checkmemory) or function() end  -- (ltests build)
for _, mode in ipairs({"generational", "incremental"}) do
  collectgarbage(mode)
  local old = {a = 0, 1, 2, 3, n = {}}
  local cls = {}
  cls.__index = cls
  setmetatable(old, cls)
  collectgarbage(); collectgarbage()   -- old/black
  local function setf(t, v) t.a = v end
  local function seti(t, i, v) t[i] = v end
  local function sett(t, k, v) t[k] = v end
  local function setcls(v) cls.m = v end
  local G = _ENV
  for i = 1, 3000 do
    setf(old, {i})
    seti(old, (i % 3) + 1, {i})
    sett(old, "n", {i})
    sett(old, string.char(97 + i % 3), {i})
    setcls({i})
    G.gx = {i}
    if i % 7 == 0 then collectgarbage("step", 1) end
    if i % 500 == 0 then check(); collectgarbage(); check() end
  end
  P(old.a[1], old[1][1], old[2][1], old[3][1], old.n[1], old.b[1], old.c[1], old.m[1], gx[1])
  -- weak tables
  local wk = setmetatable({}, {__mode = "k"})
  local wv = setmetatable({}, {__mode = "v"})
  for i = 1, 200 do
    local k = {}
    wk[k] = i; wv[i] = {}; wv["s" .. (i % 10)] = {}
    if i % 50 == 0 then collectgarbage() end
  end
  collectgarbage()
  local n = 0; for k in pairs(wk) do n = n + 1 end
  local m = 0; for k in pairs(wv) do m = m + 1 end
  P(n, m)
  -- finalizers that modify tables during GC points of the loop
  local victim = {x = 1, y = 2}
  for i = 1, 300 do
    setmetatable({}, {__gc = function() victim.x = nil; victim["z" .. i % 5] = i; victim[i % 4 + 1] = i end})
    victim.x = (victim.x or 0) + 1
    victim.y = victim.y + 1
    local q = victim[1]
    if i % 20 == 0 then collectgarbage("step", 0) end
  end
  collectgarbage()
  P(victim.y)
  -- dead keys being revived
  local d = {}
  for r = 1, 50 do
    for i = 1, 20 do d["k" .. i] = {} end
    for i = 1, 20 do d["k" .. i] = nil end
    collectgarbage("step", 0)
    for i = 1, 20 do d["k" .. i] = i end
    local s = 0; for i = 1, 20 do s = s + d["k" .. i] end
    P(s)
    for i = 1, 20 do d["k" .. i] = nil end
  end
  check()
end
for i = 1, #out do print(out[i]) end
