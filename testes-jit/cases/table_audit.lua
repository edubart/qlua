-- M12 table audit: stale per-site node caches (rehash, table swap, key
-- removed and reinserted, dummy node part), class idiom attacks (__index
-- changed/removed/chained, metatable swapped, rawset on class), array fast
-- paths at borders and with float/negative/zero keys, LEN with holes and
-- __len.  Output must equal stock Lua 5.5.1 (testes-jit/stockdiff.sh).
do
-- stale caches: rehash, table swap, key removal/reinsertion, collisions
local function get(t) return t.x end
local function set(t, v) t.x = v end
local out = {}
local function P(...) out[#out+1] = table.concat({...}, " ") end
for rep = 1, 3 do
  local t = {x = 1}
  for i = 1, 100 do
    P(tostring(get(t)))
    if i % 7 == 0 then for j = 1, i do t["k"..j] = j end end   -- rehash
    if i % 11 == 0 then t = {a=1,b=2,c=3,x=i} end            -- swap
    if i % 13 == 0 then t.x = nil; t.y = i; collectgarbage(); t.x = i * 2 end
    if i % 17 == 0 then t = setmetatable({}, {__index = function(_, k) return k .. i end}) end
    if i % 19 == 0 then t = {} end
    if i % 23 == 0 then set(t, nil); collectgarbage() end
    set(t, (get(t) or 0))
  end
end
-- many keys with forced collisions: build big tables, delete, reinsert
local keys = {}
for i = 1, 200 do keys[i] = "key" .. i end
local function rd(t) return t.key5, t.key50, t.key150 end
for rep = 1, 5 do
  local t = {}
  for i = 1, 200 do t[keys[i]] = i end
  for i = 1, 200, 2 do t[keys[i]] = nil end
  P(tostring(rd(t)))
  t.key5 = "v"; t.key50 = "w"
  P(rd(t))
  collectgarbage()
  for i = 201, 260 do t["n" .. i] = i end
  P(rd(t))
  t = {key5 = 1}
  P(tostring(rd(t)))
end
-- table that becomes empty (dummy)
local function rx(t) return t.x end
for rep = 1, 50 do
  local t = {x = rep}
  P(tostring(rx(t)))
  t.x = nil
  P(tostring(rx(t)))
  t = {}
  P(tostring(rx(t)))
  t = setmetatable({}, {__index = {x = "cls"}})
  P(tostring(rx(t)))
end
print(#out, out[1], out[50], out[#out])
local h = 0
for i = 1, #out do for j = 1, #out[i] do h = (h * 31 + out[i]:byte(j)) % 2^32 end end
print(h)
end
do
-- class idiom attacks
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, " ") end
local function call(o) return o:m() end
local function fld(o) return o.f end
local A = {m = function() return "A.m" end, f = "A.f"}
A.__index = A
local B = setmetatable({m = function() return "B.m" end}, A)
B.__index = B
local C = setmetatable({}, B)
C.__index = C
for i = 1, 200 do
  local o = setmetatable({}, C)
  P(pcall(call, o)); P(fld(o))
  if i == 20 then C.m = function() return "C.m" end end
  if i == 30 then rawset(C, "m", nil) end
  if i == 40 then C.__index = function(t, k) return "fn:" .. k end end
  if i == 50 then C.__index = nil end
  if i == 60 then C.__index = B end
  if i == 70 then setmetatable(o, A); P(pcall(call, o)); P(fld(o)) end
  if i == 80 then C.__index = C; o.m = function() return "inst" end; P(call(o)) end
  if i == 90 then C.m = 42 end
  if i == 100 then C.m = nil; B.m = nil end
  if i == 110 then A.m = nil end
  if i == 120 then A.m = type end
  if i == 130 then A.m = function() return "A2" end; A.f = nil end
  if i == 140 then rawset(B, "f", false) end
  if i == 150 then B.__index = setmetatable({}, {__index = function(_, k) return "deep" .. k end}) end
  if i == 160 then C.__index = "str" end
  if i == 170 then C.__index = C; local mt = getmetatable(C); setmetatable(C, nil) end
  if i == 180 then for j = 1, 50 do C["junk" .. j] = j end; C.m = function() return "C3" end end
  if i == 190 then for j = 1, 50 do C["junk" .. j] = nil end; collectgarbage() end
end
-- metatable swap mid-loop, key added to instance later
local M1 = {__index = {v = 1, m = function(s) return "M1" end}}
local M2 = {__index = {v = 2, m = function(s) return "M2" end}}
for i = 1, 100 do
  local o = setmetatable({}, i % 2 == 0 and M1 or M2)
  P(fld(o), o.v, o:m())
  if i % 5 == 0 then o.v = "own"; o.m = function() return "own" end; P(o.v, o:m()) end
  if i == 50 then M1.__index = M2.__index end
end
-- __index on metatable that is itself the instance; __index with flags cache
local mt = {}
local o = setmetatable({}, mt)
for i = 1, 60 do
  P(tostring(fld(o)))
  if i == 10 then mt.__index = {f = "late"} end
  if i == 20 then mt.__index = nil end
  if i == 30 then rawset(mt, "__index", {f = "raw"}) end
  if i == 40 then mt.__index = nil; collectgarbage(); mt.__index = mt; mt.f = "self" end
end
-- errors: method missing
local function callx(o) return o:nomethod() end
for i = 1, 3 do P(pcall(callx, setmetatable({}, C))) end
for i = 1, 3 do P(pcall(callx, 5)) end
for i = 1, 3 do P(pcall(callx, nil)) end
for i = 1, 3 do P(pcall(callx, "abc")) end
for i = 1, #out do print(out[i]) end
end
do
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, " ") end
local function g(t, k) return t[k] end
local function s(t, k, v) t[k] = v end
local function gi(t) return t[1], t[2], t[0], t[-1], t[255] end
local function si(t, v) t[1] = v; t[3] = v; t[200] = v end
local keys = {1, 2, 0, -1, 3, 4, 1.0, 2.0, -0.0, 0.0, 2^53, -2^53, math.maxinteger, math.mininteger, 1.5, 0/0 ~= 0/0 and 7 or 8, 5, 8, 9, 16, 17, 32, 33, "1", "a", true}
for rep = 1, 4 do
  local t = {}
  for i = 1, #keys do local k = keys[i]; P(pcall(s, t, k, i)) end
  for i = 1, #keys do local k = keys[i]; P(i, pcall(g, t, k)) end
  P(#t)
  local a = {1, 2, 3, nil, 5, nil, nil, 8}
  P(#a, gi(a)); si(a, "x"); P(#a, gi(a)); si(a, nil); P(#a, gi(a))
  local b = setmetatable({}, {__index = function(_, k) return "idx" .. tostring(k) end})
  P(gi(b)); P(g(b, 1.0), g(b, 2^53), g(b, -0.0))
  local log = {}
  local c = setmetatable({1, nil, 3}, {__newindex = function(t, k, v) log[#log+1] = tostring(k); rawset(t, k, v) end})
  si(c, "y"); s(c, 2, "z"); s(c, 2, "z2"); s(c, 1.0, "f"); s(c, 4.0, "g"); P(table.concat(log, ","), c[1], c[2], c[3], c[4], c[200])
  -- array grows on store
  local d = {}
  for i = 1, 70 do d[i] = i end
  for i = 70, 1, -3 do d[i] = nil end
  P(#d, d[1], d[69], d[70])
  for i = 71, 140 do s(d, i, i) end
  P(#d)
  -- len hints
  local e = {}
  for i = 1, 33 do e[i] = i; P(#e) end
  for i = 33, 1, -1 do e[i] = nil; P(#e) end
  local f = table.move({}, 1, 0, 1, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10})
  f[5] = nil; P(#f); f[10] = nil; P(#f); f[9] = nil; P(#f); f[4] = nil; P(#f); f[11] = 1; P(#f)
  local L = setmetatable({1, 2, 3}, {__len = function() return 42 end})
  P(#L)
  local L2 = setmetatable({1, 2, 3}, {})
  P(#L2); getmetatable(L2).__len = function() return -1 end; P(#L2)
  P(#"abc", #"", #string.rep("x", 100))
  P(pcall(function() return #5 end))
  P(pcall(function() local q = nil; return #q end))
  -- huge constructor
  local big = {1,2,3,4,5,6,7,8,9,10,1,2,3,4,5,6,7,8,9,10,1,2,3,4,5,6,7,8,9,10,1,2,3,4,5,6,7,8,9,10,1,2,3,4,5,6,7,8,9,10,1,2,3,4,5,6,7,8,9,10,x=1,y=2, table.unpack({1,2,3})}
  P(#big, big[63], big.x)
  local function va(...) return {...} end
  P(#va(), #va(nil), #va(1, nil), #va(1, nil, 3))
  local tt = {table.unpack(keys, 1, 20)}
  P(#tt)
end
-- integer-valued float keys and nil keys
local function setk(t, k) t[k] = 1 end
for i = 1, 3 do P(pcall(setk, {}, nil)); P(pcall(setk, {}, 0/0)); P(pcall(setk, setmetatable({}, {__newindex = function() end}), nil)) end
for i = 1, #out do print(out[i]) end
end
