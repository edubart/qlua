-- 't[k]' of keys that are in the parents of 't' ('__index' tables) or nowhere,
-- in regions ('tm_GETTABLE__chain'), with all changed on the way through C
collectgarbage("incremental")
local function fresh (src)
  return function (...) return assert(load(src, "=fresh"))(...) end
end
local str = fresh[=[
  local n, t, ks, f = ...
  local s, c = 0, 0
  for i = 1, n do
    if i % 50 == 0 then pcall(f, t, i) end
    local v = t[ks[i % #ks + 1]]
    if v == nil then c = c + 1 else s = s + v end
  end
  return s, c]=]
local int = fresh[=[
  local n, t, d, f = ...
  local s, c = 0, 0
  for i = 1, n do
    if i % 50 == 0 then pcall(f, t, i) end
    local v = t[i + d]
    if v then s = s + v else c = c + 1 end
  end
  return s, c]=]
local nop = function () end
local function at (n, f) return function (t, i) if i == n then f(t, i) end end end
local function class (parent, own) return setmetatable(own or {}, {__index = parent}) end
local function list (n, x) local t = {} for i = 1, n do t[i] = i * x end return t end
local base = {a = 1, b = 2.5, c = 3}
local ks = {"a", "b", "c", "zz"}

for _, th in ipairs{300, 1200} do
  print("str", str(th, class(base), ks, nop))
  print("three", str(th, class(class(class(base, {b = 7}), {q = 1})), ks, nop))
  print("nowhere", str(th, setmetatable({x = 1}, {}), ks, nop))
  print("int", int(th, class(list(100, 0.5)), 0, nop))
  print("hash", int(th, class{[5] = 1, [500] = 2, [-3] = 4, [250] = 8}, -10, nop))
  print("own", int(th, class(list(400, 1), {[20] = 0.5, [21] = false, [300] = 9}), 0, nop))
  print("none", int(th, setmetatable({}, {}), 0, nop))
  print("large", int(th, class{[(1 << 40) + 5] = 1, [6] = 2}, 1 << 40, nop))
end
-- a key gets into the table, its parent, or leaves them
print("set own", str(400, class(base), ks, at(200, function (t) rawset(t, "a", 0.25); rawset(t, "zz", 8) end)))
print("set parent", str(400, class(class(base)), ks, at(200, function (t)
  rawset(getmetatable(t).__index, "b", 100) end)))
local b2 = {a = 1, b = 2, c = 3}
print("unset", str(400, class(b2), ks, at(200, function () b2.b = nil; b2.zz = 4 end)))
print("int own", int(400, class(list(400, 1)), 0, at(200, function (t) for i = 201, 260 do rawset(t, i, 0) end end)))
print("int own false", int(400, class(list(400, 1)), 0, at(200, function (t) for i = 201, 260 do rawset(t, i, false) end end)))
print("array part", int(300, class(list(400, 1), table.pack(nil, nil, nil, 5, nil)), 0, nop))
-- the metatable, '__index', the parent change
print("no mt", str(400, class(base), ks, at(200, function (t) setmetatable(t, nil) end)))
print("mt", str(400, class(base), ks, at(200, function (t) setmetatable(t, {1, 2, 3, x = 4, __index = {a = 9}}) end)))
print("no index", str(400, class(base), ks, at(200, function (t) getmetatable(t).__index = nil end)))
print("late index", str(400, setmetatable({}, {}), ks, at(200, function (t) getmetatable(t).__index = base end)))
print("function", str(400, class(base), ks, at(200, function (t) getmetatable(t).__index = function (_, k) return #k end end)))
print("far function", int(400, class(class{}), 0, at(200, function (t)
  setmetatable(getmetatable(t).__index, {__index = function (o, k) return k end}) end)))
print("userdata", pcall(str, 400, class(base), ks, at(200, function (t) getmetatable(t).__index = io.stdout end)))
print("number", pcall(str, 400, class(base), ks, at(200, function (t) getmetatable(t).__index = 5 end)))
print("cycle", pcall(str, 400, class(base), {"a", "b", "c", "a"}, at(200, function (t)
  getmetatable(t).__index = t; rawset(t, "b", 1) end)))
-- other keys: floats with integer values, others, long strings, nil
local long = ("y"):rep(70)
for _, k in ipairs{2.0, 2.5, true, long} do
  local d = {[2] = 10, [2.5] = 20, [true] = 30, [long] = 40, a = 1}
  print("key", tostring(k):sub(1, 4), str(400, class(d), {"a", k}, nop))
  local m = {"a", "a"}
  print("key late", tostring(k):sub(1, 4), str(400, class(d), m, at(200, function () m[2] = k end)))
end
-- the result goes to the slot of the table or of the key
print((function ()
  local s = 0
  for i = 1, 500 do local t, k = class(base), "b"; t = t[k]; s = s + t; local u = class(base); k = u[k]; s = s + k end
  return s
end)())
