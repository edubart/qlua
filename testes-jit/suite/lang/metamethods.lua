-- Every event with every kind of operand and handler: Lua function, closure,
-- vararg function, C function, callable table, not callable.
local L = dofile "../_lib.lua"
local case, show = L.case, L.show
local names = setmetatable({}, {__mode = "k"})
local function obj(name, mt) local t = setmetatable({}, mt); names[t] = name; return t end
local function nm(v) return names[v] or show(v) end
local events = {add = "+", sub = "-", mul = "*", div = "/", idiv = "//", mod = "%", pow = "^", band = "&", bor = "|", bxor = "~",
  shl = "<<", shr = ">>", concat = "..", eq = "==", lt = "<", le = "<="}
local order = {"add", "sub", "mul", "div", "idiv", "mod", "pow", "band", "bor", "bxor", "shl", "shr", "concat", "eq", "lt", "le"}
local handlers = {
  lua = function(e) return function(a, b) return e .. "(" .. nm(a) .. "," .. nm(b) .. ")" end end,
  vararg = function(e) return function(...) return select("#", ...) .. e .. nm((...)) end end,
  many = function(e) return function(a, b) return nil, 2, 3 end end,
  none = function(e) return function() end end,
  c = function() return rawequal end,
  callable = function(e) return setmetatable({}, {__call = function(self, a, b) return "call" .. e .. nm(a) .. nm(b) end}) end,
  bad = function() return 42 end,
  raise = function(e) return function(a, b) error(e .. " raised", 0) end end,
  tail = function(e) return function(a, b) return nm(b, a) end end,
}
for _, h in ipairs{"lua", "vararg", "many", "none", "c", "callable", "bad", "raise", "tail"} do
  local mt, mt2 = {}, {}
  for _, e in ipairs(order) do mt["__" .. e] = handlers[h](e); mt2["__" .. e] = handlers.lua("second" .. e) end
  local A, A2, B, P = obj("A", mt), obj("A2", mt), obj("B", mt2), obj("P")
  for _, e in ipairs(order) do
    local f = load(("local a, b, n = ... local r for i = 1, 5 do r = a %s b end return r"):format(events[e]), "=vv")
    local g = load(("local a, b = ... local r = 0 for i = 1, 5 do if a %s b then r = r + 1 else r = r - 1 end end return r"):format(events[e]), "=if")
    local out = {}
    for _, p in ipairs{{A, A2}, {A, B}, {B, A}, {A, P}, {P, A}, {A, 1}, {1, A}, {A, 2.5}, {2.5, A}, {A, "s"}, {"s", A}, {A, nil}, {nil, A}, {A, A}, {P, P}, {P, B}} do
      local ok, r = pcall(f, p[1], p[2])
      local ok2, r2 = pcall(g, p[1], p[2])
      out[#out + 1] = (ok and nm(r) or L.strip(r)) .. (events[e]:find "[=<]" and "/" .. L.strip(r2) or "")
    end
    print(h, e, table.concat(out, " "))
    -- constant operands: other instructions
    local k = {}
    for _, c in ipairs{"a + 1", "a - 1", "1 - a", "a * 2", "2.5 * a", "a / 0.5", "a // 3", "7 % a", "a % 7", "a & 0xff", "1 | a", "a << 1", "1 << a", "a >> 2", "a ^ 2",
        "a .. 'x'", "'x' .. a", "a .. 1 .. 2", "a == 1", "a == 'x'", "a == nil", "a < 1", "a > 1", "1 >= a", "a <= 2.0", "a + 1000", "a + 1.5", "a ~ 1", "-a", "~a", "#a"} do
      if e == "add" then
        local ok, r = pcall(load("local a = ... local r for i = 1, 3 do r = " .. c .. " end return r", "=k"), A)
        k[#k + 1] = c .. " -> " .. (ok and nm(r) or r)
      end
    end
    if e == "add" then print(table.concat(k, "\n")) end
  end
end

-- __index and __newindex: chains, functions, tables, rawget and rawset, keys of every type
local log = {}
local function logger(tag, r) return function(t, k, v) log[#log + 1] = tag .. nm(k) .. (v ~= nil and "=" .. nm(v) or ""); return r end end
local base = {x = "bx", [1] = "b1", [2.5] = "b2.5", [true] = "bt", m = function(self, a) return self.y, a end}
local mid = setmetatable({y = "my"}, {__index = base})
local top = setmetatable({}, {__index = mid})
local fun = setmetatable({}, {__index = logger("get ", "r"), __newindex = logger "set "})
local onfun = setmetatable({}, {__index = fun, __newindex = fun})
case("chain", function(i) return top.x, top.y, top.z, top[1], top[2.5], top[true], top[i], top:m(i), rawget(top, "x") end)
case("newindex", function(i)
  local store = {}
  local t = setmetatable({a = 1}, {__newindex = store})
  t.a = 2; t.b = 3; t[1] = i > 0; t[1.5] = "f"; t[false] = "no"
  return t.a, rawget(t, "b"), store.b, store[1], store[1.5], store[false]
end)
case("functions", function(i)
  log = {}
  local r = {fun.a, fun[1], fun[i > 3], onfun.b, onfun[2.0]}
  fun.a = 1; fun[1] = 2; onfun.c = 3; onfun[nil] = 4; fun[0 / 0] = 5
  return #r, table.concat(log, ";")
end)
case("strings", function(i) local s = "abc"; return s.len, s:upper(), ("x"):rep(3), s.nope, #s, s[1] end)
case("setstring", function() local s = "abc"; s.x = 1 end)
case("loop", function() local a = {}; setmetatable(a, {__index = function(t, k) return t[k .. "x"] end}); return pcall(function() return a.a end) end)
case("indexloop", function() local a, b = {}, {}; setmetatable(a, {__index = b}); setmetatable(b, {__index = a}); return a.x end)
case("newindexloop", function() local a, b = {}, {}; setmetatable(a, {__newindex = b}); setmetatable(b, {__newindex = a}); a.x = 1 end)
-- a metatable that changes while the loop runs; fields that come and go
case("changing", function(i)
  local mt = {__index = function(_, k) return k .. "!" end, __add = function() return 1 end}
  local t, s = setmetatable({}, mt), {}
  for k = 1, 20 do
    if k == 5 then mt.__index = {v = "table"} elseif k == 9 then t.v = "own" elseif k == 13 then t.v = nil
    elseif k == 15 then setmetatable(t, nil) elseif k == 17 then setmetatable(t, {__index = {v = 7}}) end
    s[k] = tostring(t.v)
  end
  return table.concat(s, " ")
end)
case("addchange", function(i)
  local mt = {}
  local t, s = setmetatable({}, mt), {}
  for k = 1, 8 do
    if k == 3 then mt.__add = function(a, b) return "f" .. type(a) .. type(b) end elseif k == 5 then mt.__add = rawequal elseif k == 7 then mt.__add = nil end
    s[k] = tostring(select(2, pcall(function() return t + k end)))
  end
  return table.concat(s, " ")
end)
-- __call: chains, arguments, tail calls, methods
case("call", function(i)
  local c1 = setmetatable({}, {__call = function(self, ...) return select("#", ...), ... end})
  local c2 = setmetatable({}, {__call = c1})
  local c3 = setmetatable({}, {__call = c2})
  local function tail(...) return c3(...) end
  return c1(), c1(1, nil), select("#", c2(1, 2)), (select("#", c3(i > 0))), select("#", tail(1, 2, 3)), pcall(c1, 7)
end)
case("callbad", function() local t = setmetatable({}, {__call = 3}); t() end)
case("callbad2", function() local t = {f = {}}; t.f.g() end)
case("calldeep", function() local f = print; for i = 1, 300 do f = setmetatable({}, {__call = f}) end; f() end)
-- __len, __unm, __bnot, __tostring, __name, __metatable, __pairs, __close, __mode, __gc fields
case("unary", function(i)
  local n = 0
  local t = setmetatable({}, {__len = function(a, b) n = n + 1; return n end, __unm = function(a, b) return rawequal(a, b) end, __bnot = function(a, b) return a == b end})
  return #t, -t, ~t, #t, rawlen(t), rawlen "abc"
end)
case("len", function() return #setmetatable({}, {__len = function() return "x" end}), #setmetatable({1, 2}, {__len = function() return 2.5 end}) end)
case("tostring", function() return tostring(setmetatable({}, {__tostring = function() return "me" end})), pcall(tostring, setmetatable({}, {__tostring = function() return 1 end})) end)
case("name", function() local t = setmetatable({}, {__name = "My.Type"}); return tostring(t), pcall(function() return t + 1 end) end)
case("name2", function() local t = setmetatable({}, {__name = "My.Type"}); return pcall(string.rep, t), pcall(ipairs), select(2, pcall(function() return t < 1 end)), select(2, pcall(function() return t < t end)), select(2, pcall(function() return #print end)) end)
case("metatable", function() local t = setmetatable({}, {__metatable = "locked"}); return getmetatable(t), pcall(setmetatable, t, {}), getmetatable("").__index == string end)
case("pairs", function()
  local t = setmetatable({}, {__pairs = function(t) return function(_, k) if (k or 0) < 3 then return (k or 0) + 1, "v" end end, t, nil end})
  local s = ""
  for k, v in pairs(t) do s = s .. k .. v end
  return s, next(t)
end)
case("ipairs", function() local s = 0 for i, v in ipairs(setmetatable({1, 2}, {__index = function(_, i) if i < 6 then return i * 10 end end})) do s = s + v end return s end)
case("eq", function()
  local n = 0
  local mt = {__eq = function(a, b) n = n + 1; return a.v == b.v end}
  local a, b, c = setmetatable({v = 1}, mt), setmetatable({v = 1}, mt), setmetatable({v = 2}, {})
  return a == b, a ~= b, a == c, c == a, a == a, a == 1, rawequal(a, b), n
end)
-- a class library as people write it: inheritance, super calls, properties, operators
local function class(parent)
  local c = {}
  c.__index = c
  if parent then
    for k, v in pairs(parent) do if k:sub(1, 2) == "__" and k ~= "__index" then c[k] = v end end
    setmetatable(c, {__index = parent, __call = function(cl, ...) local o = setmetatable({}, cl); o:init(...); return o end})
  else
    setmetatable(c, {__call = function(cl, ...) local o = setmetatable({}, cl); o:init(...); return o end})
  end
  return c
end
local Vec = class()
function Vec:init(x, y) self.x, self.y = x, y end
function Vec.__add(a, b) return Vec(a.x + b.x, a.y + b.y) end
function Vec.__mul(a, b) if type(a) == "number" then return Vec(a * b.x, a * b.y) elseif type(b) == "number" then return Vec(a.x * b, a.y * b) end return a.x * b.x + a.y * b.y end
function Vec.__eq(a, b) return a.x == b.x and a.y == b.y end
function Vec.__lt(a, b) return a.x < b.x or a.x == b.x and a.y < b.y end
function Vec.__le(a, b) return not (b < a) end
function Vec:__tostring() return "(" .. self.x .. "," .. self.y .. ")" end
function Vec.__unm(a) return Vec(-a.x, -a.y) end
function Vec.__concat(a, b) return tostring(a) .. tostring(b) end
function Vec:len2() return self * self end
local Vec3 = class(Vec)
function Vec3:init(x, y, z) Vec.init(self, x, y); self.z = z end
function Vec3:len2() return Vec.len2(self) + self.z ^ 2 end
case("class", function(i)
  local v, w, s = Vec(1, 2), Vec3(3, 4, 5), 0
  for k = 1, 25 do
    v = v + 0.5 * w * 2
    local o = k % 3 == 0 and v or w
    s = s + o:len2() % 97
    if v < w then s = -s end
    if v == w or v <= w then s = s + 1 end
  end
  return s, v .. w, tostring(-v), "x" .. v, v ~= w, v > w, v >= w
end)
