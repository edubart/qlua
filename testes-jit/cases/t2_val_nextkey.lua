-- 'pairs' from its key (VO_NEXTK, luaJ_nextkey): over tables with an array and other
-- fields, and in loops where something runs as in tier 1 (here a call of a function of
-- the os library), so that all values are in their slots
local out = os.getenv
local function both(t) local n, s = 0, 0; for k, v in pairs(t) do n = n + 1; if type(k) == "number" then s = s + k * v else s = s - v end end return n, s end
local function slow(t) local n, s = 0, 0; for k, v in pairs(t) do out("NO_SUCH"); n = n + (type(v) == "number" and v or 1); s = s + (type(k) == "string" and #k or 1) end return n, s end
local function keys(t) local n = 0; for k in next, t do out("NO_SUCH"); if k then n = n + 1 end end return n end
local function clear(t) local n = 0; for k in pairs(t) do t[k] = nil; out("NO_SUCH"); n = n + 1 end return n, next(t) end
local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = v end return o end
local obj, long = {}, ("x"):rep(50)
local ts = {{1, 2, 3, a = 4, b = 5}, {1, 2, 3}, {a = 1, b = 2, c = 3}, {}, {1, nil, 3, [100] = 7, x = 1},
  {[1.5] = 1, [true] = 2, [obj] = 3, [long] = 4, [print] = 5, [2^60] = 6, q = 7, [-1] = 8}, {5, n = 1}}
for i = 1, 400 do
  local t = ts[i < 200 and i % 2 + 1 or i % #ts + 1]
  if i > 397 or i < 4 or i % 50 == 0 then print(i, slow(t)); print(keys(t), clear(copy(t))) end
  slow(t); keys(t); clear(copy(t))
  if i % #ts ~= 5 then local a, b = both(ts[i % #ts + 1]); if i > 390 then print(a, b) end end
end
-- the key is gone when the next one is wanted: an error, or not, as in stock Lua
local function gone(t, all)
  local n = 0
  for k, v in pairs(t) do
    n = n + 1
    for x in pairs(t) do if all or x ~= "zz" then t[x] = nil end end
    collectgarbage("step")
    out("NO_SUCH")
  end
  return n
end
for i = 1, 60 do
  local t = {}
  for j = 1, 8 do t[{}] = j; t["k" .. i .. j] = j; t[j + 0.5] = j end
  local ok, n = pcall(gone, t, true)
  if i % 20 == 0 then print(ok, n) end
end
-- another iterator in the same loop, and 'next' with a start
local function from(f, t, k) local n = 0; for a, b in f, t, k do out("NO_SUCH"); n = n + b end return n end
local list = {1, 2, 3, 4}
for i = 1, 200 do
  local r = from(next, list, i % 2 == 0 and 2 or nil)
  local q = from(i > 100 and function(t, k) return next(t, k) end or next, list)
  if i % 40 < 2 then print(i, r, q) end
end
-- 'pairs' of tables with a metatable: without '__pairs', then with it
local mt = {__index = {z = 1}}
local objs = {setmetatable({a = 1, b = 2}, mt), setmetatable({3, 4, c = 5}, mt)}
local function sum(t) local n = 0; for _, v in pairs(t) do n = n + v end return n end
local function slowsum(t) local n = 0; for _, v in pairs(t) do out("NO_SUCH"); n = n + v end return n end
for i = 1, 300 do
  if i == 200 then mt.__pairs = function(t) return next, {10, 20} end end
  if i == 280 then mt.__pairs = nil end
  local a, b = sum(objs[i % 2 + 1]), slowsum(objs[i % 2 + 1])
  if i % 33 < 2 then print(i, a, b) end
end
-- something to be closed at the end of the loop
local closed = 0
local tbc = setmetatable({}, {__close = function() closed = closed + 1 end})
local function closing(t, c) local n = 0; for _, v in next, t, nil, c do out("NO_SUCH"); n = n + v end return n end
for i = 1, 100 do local n = closing(list, i % 3 == 0 and tbc or nil); if i % 30 == 0 then print(n, closed) end end
-- the key 'true' may keep in its node what its slot held before: a string that is a key, too
local function count(t) local n = 0; for k in next, t do n = n + 1; if n > 30 then return "endless" end out("NO_SUCH") end return n end
local bad = 0
for i = 1, 60 do  -- (compiled code would not keep it: a new function each time)
  local t = load("local a = ...; local b = a; if b == a then b = true end return {[b] = 2, [a] = 1}")("key" .. i)
  for j = 1, 2 do t[j] = j end  -- (all keys get new nodes)
  if count(t) ~= 4 then bad = bad + 1 end
end
print(bad)
-- 2.0 finds the item 2, but is no key to go on from: the error of 'next' itself,
-- without a position (t2.val.nextkeyflt)
do
  local function key (v)
    for i = 1, 9 do
      if debug.getlocal(2, i) == "a" then debug.setlocal(2, i, v) end
    end
  end
  local function f (t, at, v)
    local n = 0
    for a, b in next, t do
      n = n + a
      if a == at then key(v) end
    end
    return n
  end
  local t = {10, 20, 30, 40, [2.5] = 1, [3.5] = 2}
  for i = 1, 40 do f(t, 2.5, 2.5) f(t, 3, 3) f(t) end
  for i = 1, 10 do print("float key", pcall(f, t, 3, 2.0)) print(pcall(f, t, 2.5, 3.0)) end
end
