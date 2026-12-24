-- random programs: objects that live for one turn, and what a loop keeps of
-- functions, their upvalues and classes.  lua turn.lua SEED > p.lua
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function p (f, ...) out[#out + 1] = select("#", ...) > 0 and f:format(...) or f end
p "local setmt, floor = setmetatable, math.floor"
p "local K, F, N = 3, 0.5, {a = 2, b = 1.25, f = function (x) return x + 1 end}"
p "local function inc (x) return x + K end"
p "local function dec (x) return x - K end"
p "local cur = inc"
p "G1, G2 = 5, {k = 7, h = function (x) return x * 2 end}"
local NC = R(1, 3)
local ctor = {
  "local o = setmetatable({}, C%d); o.x = x; o.y = y; return o",
  "local o = {}; setmetatable(o, C%d); o.x = x; o.y = y; return o",
  "return setmetatable({x = x, y = y}, C%d)",
  "local o = setmetatable({x = x}, C%d); o.y = y; return o",
  "local o = setmt({}, C%d); o.x = x; o.y = y; return o",
  "local o = setmetatable({}, C%d); o:init(x, y); return o",
}
local ex = {"self.x", "self.y", "K", "F", "N.a", "N.b", "N.f(self.x)", "inc(self.y)",
  "cur(self.x)", "G1", "G2.k", "G2.h(self.x)", "floor(self.y / 2)", "self:one()", "self.z"}
for c = 1, NC do
  p("local C%d = {z = %d}; C%d.__index = C%d", c, c, c, c)
  if c > 1 and R(3) == 1 then p("setmetatable(C%d, C%d)", c, c - 1) end
  p("function C%d:init (x, y) self.x = x; self.y = y end", c)
  p("function C%d:one () return %s end", c, pick{"1", "self.x", "K", "N.a", "self.z"})
  local v = R(4) == 1
  p("function C%d.new (%s) %s %s end", c, v and "..." or "x, y", v and "local x, y = ...;" or "", pick(ctor):format(c))
  for m = 1, 2 do
    p("function C%d:m%d (q) return %s %s %s end", c, m, pick(ex), pick{"+", "-", "*"}, R(3) == 1 and "q" or pick(ex))
  end
  p("C%d.__add = function (a, b) return C%d.new(a.x + b.x, a.y %s b.y) end", c, c, pick{"+", "-"})
  p("C%d.__mul = function (a, k) if k == nil then K = K + 1 end return C%d.new(a.x * %s, a.y) end",
    c, R(4) == 1 and R(NC) or c, pick{"k", "K", "N.a"})
end
p "local alt = {function (self, q) return self.x - q end, function (self) return K end}"
-- what may change, in the loop or between loops
local function change ()
  local c = R(NC)
  return pick{
    ("C%d.m1 = alt[i %% 2 + 1]"):format(c), ("C%d.m2, C%d.m1 = C%d.m1, C%d.m2"):format(c, c, c, c),
    ("C%d.new, new2 = new2 or C%d.new, C%d.new"):format(c, c, R(NC)),
    "K = K + 1", "F = F + 0.5", "N.a = N.a + 1", "N = {a = 1, b = 2.5, f = dec}", "N.f = dec",
    "cur = cur == inc and dec or inc", "G1 = G1 + 1", "G2.k = G2.k + 2", "G2.h = inc",
    ("C%d.z = i"):format(c), ("C%d.__index = C%d"):format(c, R(NC)),
    ("C%d.__newindex = rawset"):format(c), ("C%d.__newindex = nil"):format(c),
    ("C%d.extra = i"):format(c),
    ("C%d.__add, C%d.__mul = C%d.__mul, C%d.__add"):format(c, c, c, c),
    ("C%d.__add, C%d.__add = C%d.__add, C%d.__add"):format(c, R(NC), R(NC), c),
    ("setmetatable(o or t, C%d)"):format(c),
    ("setmetatable(C%d, nil)"):format(c), ("t[i %% 4 + 1] = {C%d.m1}"):format(c), "t[1] = i", "K = i % 5",
    ("pcall(function () C%d.m1 = alt[1] end)"):format(c),
    "pcall(function () K = K + 2 end)", "setmetatable, old = old or setmetatable, setmetatable",
  }
end
p "local new2, old; local t = {0, 0, 0, 0}"
local NF = R(2, 3)
for f = 1, NF do
  local a, b = R(NC), R(NC)
  p("local function f%d (n, D, g)", f)
  p("  local s, last, acc = 0, nil, C%d.new(0, 1)", a)
  p "  local o = acc"
  if R(3) == 1 then p "  for j = 1, 3 do" else p "  do" end
  p(pick{"  for i = 1, n do", "  local i = 0; while i < n do i = i + 1;"})
  p("    local o = %s", pick{("C%d.new(i, %s)"):format(a, pick{"2", "1.5", "i"}), "D.new(i, 2)",
    ("C%d.new(s %% 7, i)"):format(a)})
  for _ = 1, R(1, 3) do
    if R(3) == 1 then
      p("    %s", pick{"acc = acc + o", "acc = acc + o * 0.5", "if i % 3 > 0 then acc = o + acc end",
        "acc = o * 2; s = s + acc:one()", "if o ~= last then acc = acc + o end; s = s % 1000 + acc.x"})
    end
    p("    s = s %% 1000003 + %s", pick{"(o + acc).y", "(o * i).x", ("o:m1(%d)"):format(R(9)), "o:m2(i)", "o.x * o.y", "o.z", "g(i)", "cur(i)", "N.f(i)",
      ("C%d.new(1, i):m1(2)"):format(b), "o:one()", "G2.h(i)", ("C%d.m2(o, 3)"):format(b)})
  end
  if R(3) == 1 then p("    if i %% %d == 0 then last = o end", R(2, 9)) end
  if R(2) == 1 then p("    if i %% %d == %d then %s end", R(3, 11), R(0, 2), change()) end
  if R(5) == 1 then p("    %s", change()) end
  p "    s = s % 1000003"
  p "  end end"
  p "  return s, last and last.x, acc.x"
  p "end"
end
p "local fs = {inc, dec, function (x) return x + F end, function (x) return N.a * x end, G2.h}"
p "for i = 1, 60 do"
for f = 1, NF do
  p("  local ok, a, b, c = pcall(f%d, %d, ({%s})[i %% %d + 1], fs[i // 13 %% #fs + 1])", f, R(5, 40),
    table.concat({"C1", NC > 1 and "C2" or "C1"}, ", "), R(2))
  p("  if i > 50 or i %% 9 == 0 then print(i, %d, ok, ok and a, ok and b, ok and c) end", f)
end
for _ = 1, R(1, 3) do p("  if i %% %d == 0 then %s end", R(5, 25), change()) end
p "end"
print(table.concat(out, "\n"))
