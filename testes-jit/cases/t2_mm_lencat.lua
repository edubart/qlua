-- '#o' and 'a .. b' of objects whose '__len' and '__concat' are Lua functions:
-- regions go on in these functions ('tryoper', 'lowoper')
local mt = {}
mt.__index = mt
function mt.__len (o) return o.n end
function mt.__concat (a, b)
  local x = type(a) == "table" and a.n or a
  local y = type(b) == "table" and b.n or b
  return x + y
end
local function new (n) return setmetatable({n = n}, mt) end
local o, p = new(3), new(4.5)

local function run (name, f, ...)
  local r = {}
  for i = 1, 30 do r[1], r[2], r[3] = f(60, ...) end
  print(name, r[1], r[2], r[3])
end

run("len", function (n) local s = 0 for i = 1, n do s = s + #o end return s end)
run("len cond", function (n)
  local s = 0 for i = 1, n do if #o > 2 and i % 7 ~= #o then s = s + i end end return s end)
run("concat", function (n) local s = 0 for i = 1, n do s = s + (o .. p) end return s end)
run("concat num", function (n)
  local s = 0 for i = 1, n do s = s + (o .. i) + (i .. p) + (2.5 .. o) end return s end)
run("concat tmp", function (n)
  local s = 0 for i = 1, n do s = s + (new(i) .. new(i + 1)) + #new(i) end return s end)
run("three", function (n)
  local s = 0 for i = 1, n do s = s + (o .. p .. i) + ((o .. p) .. o) end return s end)

-- objects that give objects; one parameter only; none; no value
local V = {}
V.__concat = function (a, b) return setmetatable({x = a.x + b.x}, V) end
V.__len = function () end
run("chain", function (n)
  local a, d = setmetatable({x = 0}, V), setmetatable({x = 2}, V)
  for i = 1, n do a = a .. d end return a.x, #a end)
local W = {__concat = function (a) return a end, __len = function () return "w", 2 end}
run("first", function (n)
  local w, c = setmetatable({}, W), 0
  for i = 1, n do if (w .. i) == w then c = c + 1 end c = c + ##w end return c end)

-- ways not seen before, in the middle of the functions: exits there
local far, log = 1e9, 0
local E = {}
E.__len = function (o) if o.i > far then log = log + 1; return -o.i end return o.i end
E.__concat = function (a, b)
  local k = a.i
  if k > far then
    log = log + select("#", debug.traceback("", 1):gsub("metamethod", ""))
    k = coroutine.isyieldable() and coroutine.yield(k) or k * 2
  end
  return k + 1
end
local e = setmetatable({i = 0}, E)
local function mid (n)
  local s, t = 0, 0
  for i = 1, n do e.i = i; s = s + #e; t = t + (e .. s) * 0.5 end
  return s, t, log
end
run("mid", mid)
far = 40; run("mid far", mid)
far = 1e9; run("mid back", mid)
far = 50
local co = coroutine.wrap(function () return "end", mid(60) end)
local r, a, b, c = co()
while r ~= "end" do r, a, b, c = co(r + 1) end
print(r, a, b, c)

-- the metatable's function changes, by C; another metatable; strings; errors
local function both (n, x, y)
  local s = 0
  for i = 1, n do s = s + #x + (x .. y) end
  return s
end
run("both", both, o, p)
local old = mt.__len
pcall(rawset, mt, "__len", function (o) return o.n * 10 end); run("other __len", both, o, p)
pcall(rawset, mt, "__len", nil); run("no __len", both, o, p)
mt.__len = old
old = mt.__concat
pcall(rawset, mt, "__concat", function (a, b) return 7 end); run("other __concat", both, o, p)
pcall(rawset, mt, "__concat", math.max); print(pcall(both, 60, o, p))
mt.__concat = nil; print(pcall(both, 60, o, p))
mt.__concat = old; run("again", both, o, p)
local function cat (n, x, y) local s = 0 for i = 1, n do s = (x .. y) end return s end
run("cat", cat, o, 1); run("cat", cat, 1, o)
run("cat strings", cat, "a", "b"); run("cat numbers", cat, 1, 2)
getmetatable("").__concat = function (a, b) return 99 end
run("cat string first", cat, "a", o); run("cat string second", cat, o, 5)
getmetatable("").__concat = nil
debug.setmetatable(0, {__concat = function () return -1 end})
run("number's", cat, 1, o); run("object's", cat, o, 1)
debug.setmetatable(0, nil)
print(pcall(cat, 60, {}, o)); print(pcall(cat, 60, {}, {})); print(pcall(cat, 60, nil, o))

-- exits in the middle, called from a function that is inlined itself
do
  local G = {m = 2.5}
  local o = setmetatable({k = "m"}, {
    __len = function (t) return t.k == "n" and 1 or G[t.k] end,
    __concat = function (a, b) return b == "n" and 1 or G[b] end})
  local function len (s) return #s end
  local function cat (s) return s .. "m" end
  local t = {}
  for i = 1, 3000 do t[1] = len(o) end print(t[1])
  for i = 1, 3000 do t[2] = cat(o) end print(t[2])
end
