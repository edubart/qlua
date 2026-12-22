-- regions: objects that change in the middle of a loop which reads their
-- fields at baked places or keeps their array in a register: keys removed,
-- added, rehashed, another metatable, class changed, __index a function;
-- arrays that shrink, get holes, move; both collector modes; values that
-- only a register holds while the collector runs.
local function P(...) local t = table.pack(...) for i = 1, t.n do local v = t[i] t[i] = type(v)=="table" and "T" or tostring(v) end print(table.concat(t, " ")) end
local function add(self, v) self.n = self.n + v return self.n end
local C = {} C.__index = C C.add = add; function C.get(self) return self.x end; C.dflt = 11
local D = {} D.__index = D function D.add(self, v) self.n = self.n - v return self.n end function D.get(self) return -self.x end D.dflt = 22
local function new(x) return setmetatable({x = x, y = 2.5, n = 0}, C) end
local change = {
  function(o) o.x = nil end, function(o) o.z = 1 o.w = 2 o.v = 3 end, function(o) setmetatable(o, D) end,
  function(o) setmetatable(o, nil) o.add = add o.get = function() return 5 end end,
  function(o) o.x = nil; o.zz = 4; o.yy = 5; o.x = 9 end, function(o) o.x = "7" end, function(o) o.y = 3 end,
  function(o) for k = 1, 30 do o["k" .. k] = k end end, function(o) for k = 1, 30 do o["k" .. k] = k end for k = 1, 30 do o["k" .. k] = nil end o.q = 1 end,
  function(o) C.add = function(self, v) self.n = self.n * 2 + v return v end end, function(o) C.dflt = nil end,
  function(o) C.__index = D end, function(o) C.__index = function(t, k) return ({add = add, get = D.get, dflt = 3})[k] end end,
  function(o) o.y = nil C.y = 8.5 end, function(o) o.x = nil C.__newindex = function(t, k, v) rawset(t, k, (v or 0) + 1) end end,
  function(o) setmetatable(o, {__index = C}) end, function(o) rawset(o, "add", D.add) end,
  function(o) o.x = nil collectgarbage() o.newk = 1 end, function(o) o.n = 2^53 end, function(o) o.n = MX end,
}
local function reset() C.__index = C C.add = add C.dflt = 11 C.y = nil C.__newindex = nil end
local function f(o, n, at, ch)
  local s, t, u = 0, 0.5, 1
  for i = 1, n do
    s = s + o.x; t = t * 0.5 + o.y; o.x = i; o.y = t
    u = u + o:add(i); s = s ~ i; s = s + o.dflt
    if i == at then ch(o) end
    s = s + o:get(); t = t + o.y; u = u ~ s; o.n = o.n + 1
  end
  return s, t, u, o.x, o.n
end
for _, gc in ipairs{"incremental", "generational"} do collectgarbage(gc)
  for _, hot in ipairs{true, false} do
    if hot then for i = 1, 70 do f(new(1), 30, 0) end end
    for k, ch in ipairs(change) do for _, at in ipairs{1, 2, 17, 30} do
      P(gc, k, at, xpcall(f, debug.traceback, new(3), 30, at, ch)) reset() end
      for i = 1, 3 do f(new(1), 30, 0) end end
  end end
-- arrays that grow, shrink, get holes, move to the hash part
local function arr(a, n, at, ch)
  local s, c = 0, 0
  for i = 1, n do
    local v = a[i]; if v then s = s + v; a[i] = v + 1 else c = c + 1 a[i] = i end
    if i == at then ch(a) end
    a[#a + 1] = i; s = s ~ #a; c = c * 3; c = c + i
    local w = a[i // 2 + 1]; if w then s = s + w end
  end
  return s, c, #a
end
local ach = {function(a) for i = #a, 1, -1 do a[i] = nil end end, function(a) a[1000] = 5 end, function(a) a[3] = 0.5 end, function(a) a[3] = nil end,
  function(a) for i = 1, 200 do a[#a + 1] = i end end, function(a) setmetatable(a, {__len = function() return 7 end}) end,
  function(a) setmetatable(a, {__index = function(t, k) return k end}) for i = 5, 9 do a[i] = nil end end, function(a) a[4] = "10" end, function(a) table.remove(a, 1) end}
for r = 1, 60 do arr({1, 2, 3, 4}, 30, 0) end
for k, ch in ipairs(ach) do for _, at in ipairs{1, 5, 29} do P("arr", k, at, pcall(arr, {5, 6, 7, 8}, 30, at, ch)) end end
-- objects that only registers hold, with collections and finalizers
local fin = 0
local function mk(i) return setmetatable({v = i, w = {i}}, {__gc = function(o) fin = fin + o.v end}) end
local function hold(n, bridge)
  local s = 0
  local o = {v = 1, w = {1}}
  for i = 1, n do
    s = s + o.v; o.v = o.v + 1; s = s * 3; s = s ~ i
    local p = o.w; p[1] = s
    if i % 5 == 0 then bridge(i) end
    s = s + p[1]; o.w = {p[1]}; o.v = o.v + #o.w
    if i % 9 == 0 then o = {v = o.v, w = o.w} end
  end
  return s
end
for _, gc in ipairs{"incremental", "generational"} do collectgarbage(gc)
  for r = 1, 5 do P(gc, hold(500, function(i) mk(i) collectgarbage("step", 100) if i % 50 == 0 then collectgarbage() end end)) end
  fin = 0 for i = 1, 20 do hold(20, mk) end collectgarbage() collectgarbage() P(fin) end
-- weak tables: a value that lives only through a slot
local weak = setmetatable({}, {__mode = "v"})
local function wk(n) local s = 0 for i = 1, n do local o = {i} weak[1] = o; s = s + i * 3; s = s ~ 1; if i % 10 == 0 then collectgarbage() s = s + (weak[1] and weak[1][1] or -1000) end; s = s + o[1] end return s end
for i = 1, 3 do P(wk(60)) end
