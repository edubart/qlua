-- The value compiler: tables read and written by strings and objects that are no
-- constants, and by floats with integer values
local function hot (name, f, good, ...)
  for _ = 1, 100 do f(table.unpack(good)) end
  local r = table.pack(pcall(f, ...))
  print(name, table.unpack(r, 1, r.n))
  print(name, f(table.unpack(good)))
end
local names = {"mass", "drag", "lift", "area"}
local function weights () return {mass = 1.5, drag = 0.25, lift = 2.0, area = 0.75} end

local function read (w, ks)
  local s = 0.0
  for i = 1, 12 do s = s * 0.5 + w[ks[i % 4 + 1]] end
  return s
end
hot("read", read, {weights(), names}, weights(), {"area", "lift", "mass", "drag"})
hot("other types", read, {weights(), names}, {mass = 1, drag = "2", lift = 3.5, area = 4}, names)
hot("missing", read, {weights(), names}, {mass = 1.5}, names)
hot("inherited", read, {weights(), names},
    setmetatable({mass = 1.5}, {__index = function (_, k) return #k + 0.5 end}), names)
local function chain ()  -- many keys share their places
  local w = weights()
  for i = 1, 40 do w["k" .. i] = i + 0.5 end
  return w
end
hot("collisions", read, {weights(), names}, chain(), {"k3", "k17", "k40", "area"})

-- a store changes what is known of fields by name, and the other way around
local function both (w, ks)
  local s = 0.0
  for i = 1, 12 do
    local k = ks[i % 4 + 1]
    local a = w.mass
    w[k] = w[k] + i
    s = s * 0.5 + w.mass - a
    w.mass = w.mass * 0.5
    s = s + w[k]
  end
  return s
end
hot("both", both, {weights(), names}, weights(), {"mass", "mass", "drag", "mass"})
hot("both missing", both, {weights(), names}, {mass = 1.5}, names)
local function hoisted (w, k, n)
  local s = 0.0
  for i = 1, n do s = s + w.mass; for _ = 1, 2 do w[k] = w[k] + 1 end end
  return s
end
hot("hoisted", hoisted, {weights(), "drag", 9}, weights(), "mass", 9)

-- nil, booleans, strings, tables, functions as values
local function has (set, ks)
  local n = 0
  for i = 1, 12 do if set[ks[i % 4 + 1]] == nil then n = n + 1 end end
  return n
end
hot("nil", has, {{x = 1}, names}, {lift = false}, names)
hot("nil by __index", has, {{x = 1}, names}, setmetatable({}, {__index = weights()}), names)
local function flags (set, ks)
  local n = 0
  for i = 1, 12 do if set[ks[i % 4 + 1]] then n = n + i end end
  return n
end
hot("booleans", flags, {{mass = true, drag = false, lift = true, area = false}, names},
    {mass = false, drag = 1, lift = nil, area = false}, names)
local function twice (w, v, ks)
  local s = 0.0
  for i = 1, 12 do s = s + w[v[ks[i % 4 + 1]]] end
  return s
end
hot("names of names", twice,
    {weights(), {mass = "drag", drag = "mass", lift = "area", area = "lift"}, names},
    weights(), {mass = "drag", drag = "nothing", lift = "area", area = "lift"}, names)

-- objects as keys: tables, functions, userdata, coroutines, long strings
local function objects (mk)
  local ks, cnt = {}, {}
  for i = 1, 20 do ks[i] = mk(i); cnt[ks[i]] = i end
  return cnt, ks
end
local function count (cnt, ks)
  for i = 1, 40 do local k = ks[i % 20 + 1]; cnt[k] = cnt[k] + i end
  local s = 0
  for i = 1, 20 do s = s * 3 + cnt[ks[i]] end
  return s
end
local makers = {
  table = function (i) return {i} end,
  ["function"] = function (i) return function () return i end end,
  thread = function () return coroutine.create(print) end,
  string = function (i) return ("a long string is no key by address "):rep(3) .. i end,
}
for _, name in ipairs{"table", "function", "thread", "string"} do
  local function f (...) return count(...) end
  local a, ka = objects(makers[name])
  local b = objects(makers[name])
  hot(name, f, {a, ka}, b, ka)
end
local function long (w, k) local s = 0 for _ = 1, 9 do s = s + w[k] end return s end
local text = ("x"):rep(60)
hot("long", long, {{ab = 1}, "ab"}, {[text .. "y"] = 7}, text .. "y")
local function none (w, k) local n = 0 for _ = 1, 9 do if w[k] == nil then n = n + 1 end end return n end
hot("long, not there", none, {{ab = 1}, "no"}, {[text .. "y"] = 7}, text .. "y")

-- floats as keys
local function half (t, a, b) local s = 0 for i = a, b, 2 do s = s + t[i / 2] end return s end
hot("floats", half, {{1, 2, 3, 4, 5, 6}, 2, 12}, {1, 2, 3, 4, [2.5] = 9}, 5, 5)
hot("large floats", half, {{1, 2, 3, 4, 5, 6}, 2, 12}, {[1 << 61] = 9}, 1 << 62, 1 << 62)
local function put (t, a, b) for i = a, b, 2 do t[i / 2] = i end return t[1], t[2.5], #t end
hot("float stores", put, {{1, 2, 3, 4, 5, 6}, 2, 12}, {1, 2, 3, 4, [2.5] = 9}, 5, 5)
local function toint (x, n) local s = 0 for i = 1, n do s = s + (math.tointeger(x + i) or 100) end return s end
hot("tointeger", toint, {1.0, 9}, 1.5, 9)
print(pcall(function () local t = {} for i = 1, 9 do t[i // 9 * (0/0)] = i end end))
