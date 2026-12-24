-- fuzzgen_given.lua SEED: random loops with loops inside that call methods,
-- functions of libraries and read fields in every turn, while the objects, their classes, the
-- methods and the tables of the functions change now and then ('given' in
-- ljit_r_tr.c)
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed, 77)
local R = math.random
local out = {}
local function P (s, ...) out[#out + 1] = ... and s:format(...) or s end
local function pick (t) return t[R(#t)] end

P [[
local floor, ceil, max = math.floor, math.ceil, math.max
local LIB = {f = floor, g = ceil, h = max, x = 1}
local function class (k, parent)
  local C = {k = k, x = 1}; C.__index = C
  if parent then setmetatable(C, parent)
  else
    function C:get (x) return (self.v * C.k + x) % 1000 end
    function C:two (x, y) return (self:get(x) - y) % 1000 end
  end
  function C:put (x) self.v = (self.v + x) % 97; return self.v end
  return C
end
local A, C = class(3), class(5)
local B = class(7, A)
local CL = {A, B, C}
local function new (c, v) return setmetatable({v = v, x = 1}, c) end
local u1, u2 = new(A, 1), new(B, 2)
local function get9 (self, x) return (self.v * 9 + x) % 1000 end
local acts = {
  function (o) u1 = u2 end, function (o) u1 = new(C, 4) end, function (o) u2 = new(A, 6) end,
  function (o) setmetatable(o, C) end, function (o) setmetatable(o, A) end,
  function (o) o.get = get9 end, function (o) o.get = nil end,
  function (o) A.get = get9 end, function (o) rawset(C, "get", get9) end,
  function (o) LIB.f = ceil end, function (o) rawset(LIB, "f", floor) end,
  function (o) LIB = {f = ceil, g = floor, h = max, x = 1} end,
  function (o) for i = 1, 9 do LIB["n" .. i] = i end end,
  function (o) for i = 1, 9 do A["n" .. i] = i end end,
  function (o) for i = 1, 9 do o["n" .. i] = i end end,
  function (o) B.__index = A end, function (o) B.__index = B end,
  function (o) collectgarbage("step") end,
  function (o) o.v = o.v + 0.5 end, function (o) u1 = setmetatable({x = 1, z = 2, v = 4}, A) end,
  function (o) o.x, o.v = nil, 5 end,
}
local list = {1, 2, 3, 4, 5, 6, 7}
]]
local OBJ = {"o", "p", "u1", "u2", "(i % 3 == 0 and o or u1)", "(i > 4 and u2 or p)"}
local n = 0
local function value ()
  local k = R(10)
  if k == 1 then return ("LIB.f(i + 0.5)")
  elseif k == 2 then return ("LIB.g(s * 0.5)")
  elseif k == 3 then return ("LIB.h(s, i)")
  elseif k == 4 then return ("math.floor(s / 3)")
  elseif k == 8 then return pick(OBJ) .. ".v"
  elseif k == 9 then return ("o.v + p.v * o.k")
  elseif k == 10 then return pick{"o.x", "u1.k + u1.v", "A.k"}
  elseif k == 5 then return pick(OBJ) .. ":two(i, " .. R(9) .. ")"
  else return pick(OBJ) .. ":" .. pick{"get", "get", "put"} .. "(i)" end
end
local DIRECT = {"u1 = u2", "u2 = p", "o = u1", "p = o", "A.get = get9", "o.get = get9",
                "LIB.f = ceil", "LIB.g = floor", "LIB.x = i", "o.v = 3", "A.k = 4",
                "o.x = 'a'", "o.v = o.v + 0.5", "o = setmetatable({k = 2, v = 6}, B)", "p.k = 1.5", "C.get = A.get", "LIB = {f = floor, g = ceil, h = max, x = 2}"}
local block
local function stat (depth)
  local k = R(12)
  if k <= 5 then P("s = (s * 2 + %s) %% 100003", value())
  elseif k == 6 then P("if i == %d and on then acts[%d](%s) end", R(7), R(21), pick{"o", "p", "u1"})
  elseif k == 7 then P("if i == %d and on then %s end", R(7), pick(DIRECT))
  elseif k == 8 then P("if i %% %d == 0 then", R(4)); block(depth + 1, 2); P("end")
  elseif k == 9 then P("t[i] = %s", value())
  elseif depth < 3 then
    n = n + 1
    local j = R(5)
    if j == 1 then P("for i = 1, %d do", R(0, 4))
    elseif j == 2 then P("for _, i in ipairs(list) do")
    elseif j == 3 then P("for i, _ in next, list do")
    elseif j == 4 then P("do local i = 0; while i < %d do i = i + 1", R(0, 4))
    else P("do local i = 0; repeat i = i + 1") end
    block(depth + 1, 3)
    if j == 5 then P("until i >= %d end", R(4)) elseif j == 4 then P("end end") else P("end") end
  end
end
function block (depth, m) for _ = 1, R(m) do stat(depth) end end
for f = 1, 2 do
  P("local function f%d (o, p, on)", f)
  P("local s, t = 0, {}")
  if R(3) == 1 then block(1, 2) end
  P("for i = 1, 7 do")
  P("s = (s + %s) %% 100003", value())
  P("for j = 1, 2 do s = s + j end")
  block(1, 5)
  P("end")
  P("return s, #t end")
end
P [[
for r = 1, 24 do
  if r % 8 == 1 then
    A.get, C.get = function (self, x) return (self.v * 3 + x) % 1000 end,
                   function (self, x) return (self.v + x) % 1000 end
    A.k = 3; B.__index = B; LIB = {f = floor, g = ceil, h = max, x = 1}
    u1, u2 = new(A, 1), new(B, 2)
  end
  local o, p = new(CL[r % 3 + 1], r), new(r > 12 and A or B, 5)
  print(r, pcall(f1, o, p, r % 4 == 0))
  print(r, pcall(f2, p, o, r % 5 == 0))
end]]
print((table.concat(out, "\n"):gsub("local function f%d %(o, p, on%)\n", "%0local i = 0\n")))
