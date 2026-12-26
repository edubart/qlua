-- Fields that get a value of another type each time, in the value compiler ("vnamed"):
-- __newindex where they are nil by turns, methods that they shadow or are, collections.
-- mutate: t2.val.anymeta
local P = {} P.__index = P
function P:step(x) if self.spare then local g = self.spare self.spare = nil return g end self.spare = x * 0.5 return x end
local function run(o, n) local s = 0.0 for i = 1, n do s = s + o:step(i + 0.25) end return s, o.spare end
local a = setmetatable({spare = 1.5, z = 1}, P)
print(run(a, 301)) print(run(a, 100))
-- each type by turns
local vals = {1, 2.5, "x", true, false, 0, {}, print, 1 << 60, function() end, -0.0, ("y"):rep(60)}
local function all(o, n) local c = 0 for i = 1, n do local v = vals[i % 13 + 1] o.f = v
  if o.f ~= v then c = c + 1 end if o.f then c = c + 10 end collectgarbage("step", 0) end return c, type(o.f) end
print(all({f = 1}, 400)) print(all(setmetatable({f = 1, g = 2}, P), 400)) print(all({f = 0}, 13))
-- __newindex where it is nil by turns
local log = 0
local M = {} M.__index = M
local q = setmetatable({f = 1, g = 2}, M)
local function ni(o, n) local s = 0 for i = 1, n do o.f = nil o.f = i if i % 3 == 0 then o.f = i / 2 end s = s + (rawget(o, "f") or 100) end return s, log end
print(ni(q, 200)) M.__newindex = function(t, k, v) log = log + 1 end print(ni(q, 200)) M.__newindex = nil print(ni(q, 200))
-- a method that a field shadows, then not
local C = {name = function() return 1 end} C.__index = C
local ob = setmetatable({name = 1, k = 0}, C)
local function sh(o, n) local s = 0 for i = 1, n do
  if i % 4 == 0 then o.name = nil elseif i % 4 == 1 then o.name = function() return i end else o.name = nil end
  s = s + o:name() end return s end
print(sh(ob, 300))
-- class whose method is replaced through a field store
local D = {m = function() return 1 end, n = 1} D.__index = D
local od = setmetatable({}, D)
local fs = {function() return 2 end, 5, function() return 3 end}
local function rep(d, o, n) local s = 0 for i = 1, n do d.m = fs[i % 3 + 1] if i % 3 ~= 1 then s = s + o:m() end end return s end
print(rep(D, od, 300))
-- collected
local w = {f = 1, g = 1}
local function gc(o, n) local s = 0 for i = 1, n do o.f = nil if i % 50 == 0 then collectgarbage() end o.f = i % 2 == 0 and {i} or i
  s = s + (i % 2 == 0 and o.f[1] or o.f) end return s end
print(gc(w, 400))
local function sometimes(o, n) for i = 1, n do if i % 3 == 0 then o.f = nil end o.f = i end return o.f, log end
local M2 = {} M2.__index = M2
local q2 = setmetatable({f = 1, g = 2}, M2)
print(sometimes(q2, 200)) print(sometimes(q2, 700)) M2.__newindex = function() log = log + 1 end
print(sometimes(q2, 200)) M2.__newindex = nil print(sometimes(q2, 200))
