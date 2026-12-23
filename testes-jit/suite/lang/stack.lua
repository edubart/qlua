-- Every kind of call at every depth of a fresh coroutine: its stack and its
-- list of frames start small, so that each of them has to grow inside each
-- call; and near the limits of the stack and of nested C calls.
local L = dofile "../_lib.lua"
local C = setmetatable({v = 2}, {__index = function(t, k) return k end, __add = function(a, b) return b end, __call = function(self, x) return x end, __len = function() return 7 end, __concat = function(a, b) return "c" end, __eq = function() return true end, __lt = function() return false end, __newindex = function(t, k, v) rawset(t, "last", v) end})
local C2 = setmetatable({}, getmetatable(C)); local N = setmetatable({}, {__newindex = function() end})
local function va(...) return select("#", ...), ... end
local function leaf(a) return a + 1 end
local function many() return 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 end
local ops = {   -- (each does one thing; its value is checked)
  abs = function(x) return math.abs(-x) end, sqrt = function(x) return math.sqrt(x * x) end, floor = function(x) return math.floor(x + 0.5) end, max = function(x) return math.max(x, 1.5) end, sin = function(x) return math.sin(x) end, log = function(x) return math.log(x + 1) end,
  byte = function(x) return ("abc"):byte(2) end, bytes = function(x) return ("abcdef"):byte(1, -1) end, sub = function(x) return ("abcdef"):sub(x % 3 + 1, 4) end, char = function(x) return string.char(65 + x % 9, 66) end, type = function(x) return type(x) end, select = function(x, ...) return select("#", x, ...), (select(1, x, 2)) end, tostring = function(x) return tostring(x) end, format = function(x) return ("%d-%s"):format(x, "a") end, rep = function(x) return ("ab"):rep(2) end,
  concat = function(x) return "a" .. x .. "b" .. x end, tconcat = function(x) return table.concat({1, 2, x}, ",") end, insert = function(x) local t = {}; table.insert(t, x); return #t end, remove = function(x) return table.remove({x, 2}) end, unpack = function(x) return table.unpack({1, 2, 3, x}) end, pcall = function(x) return pcall(leaf, x) end, setmt = function(x) return setmetatable({}, C) ~= nil end, ipairs = function(x) local s = 0 for i, v in ipairs{1, 2, x} do s = s + v end return s end, pairs = function(x) local s = 0 for k, v in pairs{1, 2, x} do s = s + v end return s end, next = function(x) return next{x} end,
  index = function(x) return C.foo end, add = function(x) return C + x end, call = function(x) return C(x) end, len = function(x) return #C end, cat = function(x) return C .. "x" end, eq = function(x) return C == C2 end, lt = function(x) return C < C2 end, newindex = function(x) N.x = x; return 1 end,
  lua = function(x) return leaf(x) + leaf(1) end, tail = function(x) return leaf(x) end, vararg = function(x) return va(x, 2, 3) end, many = function(x) return many() end, closure = function(x) local v = x; local function f() v = v + 1; return v end f(); return f() end, loop = function(x) local s = 0.5 for i = 1, 10 do s = s + leaf(i) * 0.5 end return s end, close = function(x) local c <close> = setmetatable({}, {__close = function() end}); return x end, err = function(x) local ok, e = pcall(error, x); return ok, e end, yield = function(x) return (coroutine.wrap(function() coroutine.yield(x) end)()) end, bigframe = function(x) local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13, a14, a15, a16, a17, a18, a19, a20 = many(); return a1 + a10 + x end,
}
local names = {} for k in pairs(ops) do names[#names + 1] = k end table.sort(names)
local function deep(d, f, x) if d == 0 then return f(x) end local a <const>, b = d, x; return (function(...) return ... end)(deep(d - 1, f, x)) end
local function flat(d, f, x) local a, b, c = 1, 2, 3; if d == 0 then return f(x) end local r = table.pack(flat(d - 1, f, x)); return table.unpack(r, 1, r.n) end
for _, n in ipairs(names) do
  local seen = {}
  for d = 0, 45 do for _, g in ipairs{deep, flat} do
    local s = L.show(coroutine.wrap(function() return g(d, ops[n], 5) end)())
    if not seen[s] then seen[s] = true; print(n, d, s) end
  end end
end
-- near the end of the stack: how it fails depends on the call, not on the mode
-- (incremental: in stock Lua's generational mode a recursion this deep that makes
-- strings takes minutes, a young collection every few calls looks at the whole stack)
collectgarbage "incremental"
local function reach(f) local n = 0 local function go() n = n + 1; f(5); return 1 + go() end local ok, e = pcall(go); return ok, (tostring(e):gsub("^[^:]*:%d+: ", ""):match "^[^\n]*"), n > 1000 end
for _, n in ipairs{"sub", "index", "bigframe"} do print(n, reach(ops[n])) end
-- at the limit of nested C calls (about 200): Lua, metamethods, pcall and coroutines on top of each other
local function nestc(n, f) if n == 0 then return f(5) end return select(2, pcall(string.gsub, "x", "x", function() local r = nestc(n - 1, f); return tostring(r) end)) end
for _, n in ipairs(names) do   -- the first depth where it fails, and how
  local last, f, one = L.show((nestc(60, ops[n]))), ops[n], true
  for k = 180, 210 do   -- (a nested gsub and pcall count twice, a pcall once)
    one = not one
    local d, g = k // 2, one and function(x) return select(2, pcall(f, x)) end or f
    local s = L.show((nestc(d, g))):gsub("[%w_]+%.lua:%d+: ", "")
    if s ~= last then io.write(n, " ", k, " ", s, "; "); last = s end
  end
  print()
end
