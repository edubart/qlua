-- decide: inlined: compiled 52
-- 'return f(g(x))': the inner call, open, is inlined, and the outer one, a tail
-- call; the functions come from closures of the same code with other upvalues

local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "table" or tostring(t[i]) end
  return t.n .. ": " .. table.concat(t, " ")
end

local function compose (f, g) return function (x) return f(g(x)) end end
local function curry (f, a) return function (b) return f(a, b) end end
local add, mul = function (a, b) return a + b end, function (a, b) return a * b end
local function map (t, f) local r = {} for i = 1, #t do r[i] = f(t[i]) end return r end
local function sum (t) local s = 0 for i = 1, #t do s = s + t[i] end return s end
local range = {} for i = 1, 60 do range[i] = i end

-- new closures at each turn; then other functions, that give none or several
for k = 1, 60 do
  local r = map(range, compose(curry(add, k), curry(mul, 3)))
  if k % 10 == 0 then print(k, sum(r), r[60]) end
end
local others = {
  curry(mul, 0.5), function (x) return x, x end, function (x) return -x, 1, 2 end,
  function () end, function (x) return tostring(x) end, math.floor, print and select,
  function (...) return ... end, function (x) if x > 50 then return {} end return x end,
  function (x) if x == 55 then error("at " .. x) end return x end,
  setmetatable({}, {__call = function (_, x) return x + 1 end}), 12,
}
for i, g in ipairs(others) do
  local a = i == 7 and "#" or 1
  for j = 1, 2 do
    deep(9)
    local f = j == 1 and compose(curry(add, 1), g) or compose(g, curry(add, 2))
    local ok, r = pcall(map, range, f)
    print(i, j, ok, ok and show(r[1], r[2], r[59], r[60]) or r)
    ok, r = pcall(map, range, compose(curry(add, 1), curry(mul, 2)))
    print(ok, show(r[1], r[60]))
  end
end

-- in the function that is called last: all of its results
do
  local function g (x) return x + 1 end
  local function none () end
  local function all (...) return select("#", ...), ... end
  local function two (x) return x, x end
  local h1 = function (x) return all(x, g(x)) end
  local h2 = function (x) return two(g(x)) end
  local h3 = function (x) return two(none(x)) end
  local h4 = function (x) return all(x, two(x)) end
  local h5 = function (x) return add(x, g(x)) end
  local h6 = function (x) return math.max(x, g(x)) end
  local h7 = function (x) return (g(g(x))) end
  local function run (h, v) local a, b, c; for i = 1, 100 do a, b, c = h(v) end return a, b, c, h(v) end
  for i, h in ipairs {h1, h2, h3, h4, h5, h6, h7} do
    deep(9)
    print("last", i, show(run(h, 5)), show(run(h, 2.5)))
    print("bad", i, show(pcall(run, h, "x")))
    deep(9); run(h, 1); print("nan", i, show(run(h, math.huge - math.huge == 0 and 1 or -1)))
  end
end

-- frames: an error and a traceback in either
do
  local at, where = 0, 0
  local function look (n, x) if x == at and where == n then return debug.traceback("tb", 1):gsub("%s+%[C%].*", "") end end
  local out
  local g = function (x) out = look(1, x) or out; return x end
  local f = function (x) out = look(2, x) or out; return x + 1 end
  local h = compose(f, g)
  local function run () local s = 0 for i = 1, 100 do s = s + h(i) end return s end
  for w = 1, 2 do
    for _, k in ipairs {0, 100, 7} do at, where, out = k, w, nil; deep(9); print(run(), out) end
  end
end
do  -- (here both are inlined up to the error, in the one or the other)
  local bad = {}
  local function run (h, k) local s = 0 for i = 1, 100 do s = s + h(i == k and bad or i) end return s end
  local h1 = compose(function (x) return x + 1 end, function (x) return x end)
  local h2 = compose(function (x) return x end, function (x) return x + 1 end)
  for _, h in ipairs {h1, h2} do
    run(h, 0); run(h, 0); deep(9)
    print((select(2, xpcall(run, debug.traceback, h, 90)):gsub("%s+%[C%].*", "")))
  end
end

-- yields and hooks in between
do
  local function run (y)
    local h = compose(function (x) if x == y then coroutine.yield("f") end return x + 1 end,
                      function (x) if x == y then coroutine.yield("g") end return x * 2 end)
    local s = 0
    for i = 1, 100 do s = s + h(i) end
    return s
  end
  print(run(-1), run(-1))
  local co = coroutine.wrap(run); print(co(60), co(), co())
  local n = {}
  local h = compose(curry(add, 1), curry(mul, 3))
  local function hooked (k) local s = 0 for i = 1, k do s = s + h(i) end return s end
  hooked(100); hooked(100)
  debug.sethook(function (e, l) n[#n + 1] = e .. (l or "") end, "crl")
  hooked(3)
  debug.sethook()
  print(#n, table.concat(n, " "))
end
