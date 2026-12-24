-- objects that get their fields after the constructor: virtual tables with a
-- metatable and new keys
local function show (...) print(...) end
local P = {}; P.__index = P; P.z = "class z"; P.y = "class y"
function P.new (x, y) local self = setmetatable({}, P); self.x = x; self.y = y; return self end
function P:area () return self.x * self.y end
local function order (o) local t = {} for k, v in next, o do t[#t + 1] = tostring(k) .. "=" .. tostring(v) end table.sort(t); return table.concat(t, " ") .. " " .. #t end
local function rawo (o) local t = {} for k in next, o do t[#t + 1] = k end return table.concat(t, " ") end
-- 1 plain, last one gets real
do local s, last = 0
  for i = 1, 300 do local p = P.new(i, 2); s = s + p:area(); if i % 97 == 0 then last = p end end
  show(s, order(last), last.z, getmetatable(last) == P) end
-- 2 missing keys go to __index between the stores
do local r
  for i = 1, 300 do local o = setmetatable({}, P); local a = o.y; o.x = i; local b = o.y; o.y = i + 1; r = a .. b .. o.y .. o.x end
  show(r) end
-- 3 __newindex appears later, by rawset of the metatable
do local M, log, s = {}, 0, 0
  local function mk (i) local o = setmetatable({}, M); o.a = i; o.b = 2; return (o.a or 0) + (o.b or 0) end
  for r = 1, 4 do for i = 1, 100 do s = s + mk(i) end
    if r == 2 then M.__newindex = function (t, k, v) log = log + 1; if k == "a" then rawset(t, k, v * 2) end end end end
  show(s, log) end
-- 4 fields on one path only
do local s, last = 0
  for i = 1, 400 do local o = setmetatable({}, P); o.a = i; if i % 3 == 0 then o.b = i end; o.c = 1
    s = s + o.a + (o.b or 0) + o.c; if i > 398 then last = o; show(order(last)) end end
  show(s) end
-- 5 nil values, value changes kind
do local n = 0
  local vals = {1, 2.5, "s", false, nil}
  for r = 1, 5 do for i = 1, 100 do local o = setmetatable({}, P); o.a = vals[r]; o.y = vals[r]; o.b = i
    if o.a == nil then n = n + 1 end; if o.y == "class y" then n = n + 1000 end
    if i == 100 then show(r, order(o), o.y) end end end
  show(n) end
-- 6 key order and sizes as the grown table has them (next, also after removing)
do for i = 1, 200 do local o = {}; o.a = 1; o.b = 2; o.c = 3; o.d = i; o.e = 5
    if i == 200 then local c = 0 for k, v in pairs(o) do o[k] = nil; c = c + 1 end; show(c, next(o)) end end end
-- 7 __index function, seeing the table between stores
do local seen = 0
  local M = {__index = function (t, k) local c = 0 for _ in next, t do c = c + 1 end; seen = seen + c; return k end}
  for i = 1, 200 do local o = setmetatable({}, M); local a = o.p; o.q = i; local b = o.p; o.p = 3; seen = seen + o.p end
  show(seen) end
-- 8 inherited init
do local B = {}; B.__index = B
  function B:init (x) self.x = x; self.n = 0 end
  local D = setmetatable({}, B); D.__index = D
  function D:init (x, y) B.init(self, x); self.y = y end
  local s, keep = 0
  for i = 1, 300 do local o = setmetatable({}, D); o:init(i, 3); o.n = o.n + 1; s = s + o.x * o.y + o.n; keep = o end
  show(s, order(keep)) end
-- 9 statement form
do local s, keep = 0
  for i = 1, 300 do local o = {}; setmetatable(o, P); o.x = i; o.y = 4; s = s + o:area(); keep = o end
  show(s, order(keep)) end
-- 10 error in the middle: how far was it built
do local got
  local function f (i, v) local o = setmetatable({}, P); got = nil; o.a = i; if i == 250 then got = o end; o.b = v + 1; return o.b end
  local r for i = 1, 260 do r = pcall(f, i, i == 250 and {} or i); if not r then show(i, order(got)) end end end

-- 11 the same places as in a table that grows by the same stores
do local names = {"a","b","c","d","e","f","g","h"}
  local bad = 0
  for n = 1, 8 do for v = 1, 40 do
    local src = {"local P = {}; P.__index = P; local keep; for i = 1, 60 do local o = setmetatable({}, P); "}
    local ref = {}
    for k = 1, n do local key = names[k] .. v; src[#src + 1] = "o." .. key .. " = i; "; rawset(ref, key, 60) end
    src[#src + 1] = "local s = 0; s = s + o." .. names[1] .. v .. "; keep = o end return keep"
    local o = load(table.concat(src))()
    local r1, r2 = rawo(o), rawo(ref)
    if r1 ~= r2 then bad = bad + 1; if bad < 4 then print(n, r1, "|", r2) end end
  end end
  show("other order", bad) end
-- 12 '__newindex' while the loop runs (t2.virt.newindex)
do
  local M = {}; M.__index = M
  local log = 0
  local function mk (i) local o = setmetatable({}, M); o.a = i; o.b = i + 1; return (o.a or 0) + (o.b or 0) end
  local on = {function () end, function () M.__newindex = function (t, k, v) log = log + 1; rawset(t, k, 1) end end}
  local function run (n, k) local s = 0
    for i = 1, n do if i == n - 20 then pcall(on[k]) end; s = s + mk(i) end
    return s end
  for r = 1, 6 do show(run(60, r == 6 and 2 or 1), log) end
end
