-- fuzzgen_still.lua SEED: random loops that read and store the same fields and
-- items again and again, through several names of the same tables, over branches and
-- small functions ('values' in ljit_r_tr.c)
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed, 79)
local R = math.random
local out = {}
local function P (s, ...) out[#out + 1] = ... and s:format(...) or s end
local function pick (t) return t[R(#t)] end

P [[
local count = 0
local function new (v)
  return {x = v, y = v + 1, z = 0.5 * v, s = {x = 1, y = v, z = 2.5}, v, v + 2, v * 0.5}
end
local up, uq = new(1), new(2)
g = new(3)
local function get (o) return o.x end
local function put (o, v) o.x = v end
local function putn (o, i, v) o[i] = v; return o[1] end
local function swap (o) local a = o.x; o.x = o.y; o.y = a end
local function other () up = uq end
local C = {}; C.__index = C
function C:inc (k) self.x = self.x + 1; if self.x > k then self.x = 0 end; return self.x end
function C:both () return self.x + self.y end
local MT = {__index = function (t, k) count = count + 1; return count end,
            __newindex = function (t, k, v) count = count + 1; rawset(t, k, v + 1) end}
local acts = {
  function (o, p) o.s = p.s end, function (o, p) up, uq = o, p end,
  function (o, p) g = p end, function (o) o.x, o.y = 7, 8.5 end,
  function (o) o[1], o[2] = 2.5, 1 end, function (o) o.x = nil; setmetatable(o, MT) end,
  function (o) o[2] = nil; setmetatable(o, MT) end, function (o) o.s = new(1).s end,
  function (o, p) o.s = p end, function (o) for i = 5, 9 do o[i] = i end end,
  function (o) for i = 1, 9 do o["n" .. i] = i end end,
  function () uq = up end, function (o) o.z, o[3] = 3, 3 end,
}
]]
-- (types stay mostly the same: 'a', 'b', "x", "y", 1, 2 are integers)
local OBJ = {"o", "p", "q", "q", "o", "o.s", "q.s", "up", "g"}
local IF, FF = {".x", ".x", ".y", "[1]", "[1]", "[2]", "[k]"}, {".z", "[3]"}
local function place (flt)
  local f = pick(flt and FF or IF)
  local o = pick(OBJ)
  if f:sub(1, 1) == "[" and o:find("%.s") then o = "q" end
  return o .. f
end
local function value (flt)
  local r = R(8)
  if r <= 4 then return place(flt) end
  if r == 5 then return flt and "c" or pick {"a", "b"} end
  if r == 6 then return flt and "0.5" or pick {"1", "i", "0"} end
  if r == 7 and not flt then return ("get(%s)"):format(pick(OBJ)) end
  return ("(%s %s %s) %% 1000"):format(place(flt), pick {"+", "-", "*"}, place(flt))
end
local stat
local function block (d) for _ = 1, R(3) do stat(d + 1) end end
function stat (d)
  local r = R(d > 1 and 14 or 18)
  local flt = R(4) == 1
  local var = flt and "c" or pick {"a", "b"}
  if r <= 5 then P("%s = %s", var, value(flt))
  elseif r <= 9 then P("%s = %s", place(flt), value(flt))
  elseif r == 10 then P("s = (s * 3 + %s) %% 100003", place(flt))
  elseif r == 11 then P("%s = %s", pick {"q", "q", "up"}, pick {"o", "p", "(a > 1 and o or p)"})
  elseif r == 12 then
    P(pick {"put(%s, %s)", "swap(%s)", "a = putn(q, k, %s)", "a = C.inc(%s, 9)",
            "b = C.both(%s)", "other()"}, pick(OBJ), pick {"a", "b"})
  elseif r == 13 then P "k = i % 2 + 1"
  elseif r == 14 then P("%s = %s", place(flt), var)
  elseif r <= 16 then
    P("if %s %s %s then", value(), pick {"<", ">", "==", "~="}, value()); block(d)
    if R(2) == 1 then P "else"; block(d) end
    P "end"
  elseif r == 17 then P("for j = 1, %d do", R(4)); block(d); P "end"
  else P("if i == %d then acts[%d](%s, %s) end", R(40, 120), R(13), pick(OBJ), pick(OBJ)) end
end
for f = 1, 3 do
  P("local function f%d (o, p, n)\n  local q, a, b, c, k, s = o, 1, 2.5, 3, 1, 0\n  for i = 1, n do", f)
  P "q = i % 3 == 0 and o or p"
  for _ = 1, R(4, 12) do stat(0) end
  P "  s = (s * 3 + a + b + c) % 1000003\n  end\n  return s, a or 0, b or 0, c or 0\nend"
end
P [[
local function show (...)
  for _, v in ipairs {...} do io.write(type(v) == "table" and "t" or tostring(v), " ") end
end
local function fields (o)
  show(rawget(o, "x") or 0, rawget(o, "y") or 0, o.z or 0, rawget(o, 1) or 0, rawget(o, 2) or 0)
end
for r = 1, 4 do
  for i, f in ipairs {f1, f2, f3} do
    local o, p = new(r), new(r + 1)
    if r == 3 then p = o end
    show(pcall(f, o, p, 130)); fields(o); fields(p); fields(up); print(count)
  end
end]]
print(table.concat(out, "\n"))
