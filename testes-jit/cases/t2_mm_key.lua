-- '__index' and '__newindex' functions reached with the key in a variable, in
-- loops that are regions: what 'tr_mmindexk' checks, each thing changed on the
-- way (through C, so that the loop goes on in the region)
collectgarbage("incremental")
local log = {}
local MT = {__index = function (t, k) if type(k) == "number" then return k * 2 end return 200 end}
local WT; WT = {__newindex = function (t, k, v) log[k] = v end}

-- (each run has a new function: a place where a check failed is not inlined again)
local function fresh (src)
  return function (...) return assert(load(src, "=fresh"))(...) end
end
local read = fresh[=[
  local n, t, ks, at, f = ...
  local s = 0
  for i = 1, n do
    if i % 50 == 0 then pcall(f, t, i, at) end
    s = s + t[ks[i % 4 + 1]]
  end
  return s]=]
local readi = fresh[=[
  local n, t, at, f, d = ...
  local s = 0
  for i = 1, n do
    if i % 50 == 0 then pcall(f, t, i, at) end
    s = s + t[i + d]
  end
  return s]=]
local write = fresh[=[
  local n, t, at, f = ...
  for i = 1, n do
    if i % 50 == 0 then pcall(f, t, i, at) end
    t[i] = i
  end
  return n]=]
local nop = function () end
local function run (r, ...) return pcall(r, ...) end
local function at200 (f)
  return function (t, i, at) if i == 200 then f(t, i) end end
end
local function new (h) return setmetatable(h or {}, MT) end
local keys = {"a", "b", 3, "c"}
for r = 1, 3 do
  print("read", run(read, 400, new(), keys, 0, nop))
  print("readi", run(readi, 400, new(), 0, nop, 0))
  print("write", run(write, 400, setmetatable({}, WT), 0, nop), log[7], #log)
end
-- the key gets there: in the hash part (as string, integer), in the array part
for _, k in ipairs{"a", "b", "c", 3} do
  print("there", k, run(read, 400, new(), keys, 200, at200(function (t) rawset(t, k, 0.5) end)))
end
print("item", run(readi, 400, new{1.5, 2.5, 3.5}, 0, nop, 0))
print("item late", run(readi, 400, new{nil, nil, nil, 7}, 0, nop, 0))
print("array", run(readi, 40, new{1.25, 1.25, 1.25, 1.25, 1.25, 1.25, 1.25, 1.25}, 0, nop, -20))
local readd = fresh[=[
  local n, t, f = ...
  local s = 0
  for i = 1, n do
    if i % 50 == 0 then pcall(f, t, i) end
    s = s + t[i]
  end
  return s]=]
local function hollow (n)  -- an array without values
  local t = {}; for i = 1, n do t[i] = i end; for i = 1, n do t[i] = nil end
  return new(t)
end
print("array late", run(readd, 400, hollow(512), at200(function (t)
  rawset(t, 201, 0.5); rawset(t, 290, 0.25); rawset(t, 512, 9) end)))
print("array end", run(readd, 600, hollow(512), at200(function (t) rawset(t, 512, 0.5) end)))
print("hash", run(readi, 400, new{[300] = 1e6, [-5] = 1e7}, 0, nop, -10))
print("hash one", run(readi, 400, new{[300] = 1e6}, 0, nop, 0))
print("large", run(readi, 400, new{[(1 << 40) + 5] = 1e6, [6] = 9}, 0, nop, 1 << 40))
-- a key that is there without a value calls the function
print("empty", run(readi, 400, (function () local t = new{[300] = 1, [301] = 1}; t[300] = nil; return t end)(), 0, nop, 0))
-- keys of other types: the same bits as another key's; long strings
local long = ("x"):rep(60)
for _, k in ipairs{3.0, 2.5, true, long, "zz"} do
  local t = new{[3] = "no", [0.5] = 7}; rawset(t, 3, nil)
  print("type", tostring(k):sub(1, 5), run(read, 400, t, {"a", "b", 3, "c"}, 200, at200(function () keys[2] = k end)))
  print("type", tostring(k):sub(1, 5), run(read, 400, t, {"a", k, 3, "c"}, 0, nop))
  local ks = {"a", "b", 3, "c"}
  print("late", run(read, 400, new{[k] = 0.25}, ks, 200, at200(function () ks[2] = k; ks[3] = k end)))
end
keys[2] = "b"
print("nil", run(read, 400, new(), {"a", "b"}, 0, nop))
-- the bits of an integer key that are those of a string's address do not matter;
-- those of a float key are another key
print("float", run(readi, 400, new{[2.5] = 1e9}, 0, nop, 0.5))
-- the object, its metatable and the function change
local ks = {"a", "b", 3, "c"}
print("no mt", run(read, 400, new(), ks, 200, at200(function (t) setmetatable(t, nil) end)))
print("other mt", run(read, 400, new(), ks, 200, at200(function (t)
  setmetatable(t, {a = 1, b = 2, c = 3, d = 4, __index = function () return 1 end}) end)))
print("other fn", run(read, 400, new(), ks, 200, at200(function (t)
  setmetatable(t, {__index = function () return 1 end}) end)))
print("other key", run(read, 400, new(), ks, 200, at200(function (t)
  setmetatable(t, {__newindex = MT.__index}) end)))
print("a table", run(read, 400, new(), ks, 200, at200(function (t)
  setmetatable(t, {__index = {a = 1, b = 2, c = 3, [3] = 4}}) end)))
local obj = fresh[=[  -- (the object is no table any more)
  local n, box, ks, f = ...
  local s = 0
  for i = 1, n do
    if i % 50 == 0 then pcall(f, box, i) end
    s = s + (box.t[ks[i % 4 + 1]] or 0)
  end
  return s]=]
for _, v in ipairs{"str", 5, true} do
  print("no table", pcall(obj, 400, {t = new()}, ks, at200(function (b) b.t = v end)))
end
-- stores: a value there, none, and the function gets the right three
log = {}
print("set item", run(write, 400, setmetatable({1, 2, 3, [390] = 1}, WT), 0, nop), log[3], log[4], log[390], log[391])
print("set late", run(write, 400, setmetatable({}, WT), 200, function (t, i, at)
  if i == 200 then rawset(t, i, 0); rawset(t, i + 3, 0) end end), log[199], log[200], log[203])
-- a cache that fills itself
local calls = 0
local memo = setmetatable({}, {__index = function (t, k) calls = calls + 1; local v = k * k; t[k] = v; return v end})
local function fill (n, m) local s = 0 for i = 1, n do s = s + memo[i % m + 1] end return s end
for r = 1, 5 do print("memo", fill(500, 40 * r), calls) end
-- the result of an exit inside, and an error, a yield
local inner = setmetatable({}, {__index = function (t, k) if k == 350 then return "10" end return k end})
print("inside", run(readi, 400, inner, 0, nop, 0))
local bad = setmetatable({}, {__index = function (t, k) if k > 350 then error("k " .. k, 0) end return k end,
                              __newindex = function (t, k, v) if k > 350 then error("n " .. k) end end})
print("error", run(readi, 400, bad, 0, nop, 0)); print("error", run(write, 400, bad, 0, nop))
local y = setmetatable({}, {__index = function (t, k) if k % 150 == 0 then return coroutine.yield(k) end return k end})
local co = coroutine.wrap(function () return readi(400, y, 0, nop, 0) end)
print(co(), co(1000), co(0.5))

-- (t2.mm.fn) from there on the event has something that is no Lua function
for _, no in ipairs{3, 2.5, true, rawlen} do
  local t = setmetatable({}, {__index = MT.__index})
  print("no function", run(read, 400, t, {"a", "b", "c", "d"}, nil,
    function (t, i) if i == 200 then rawset(getmetatable(t), "__index", no) end end))
end
