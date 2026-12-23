-- fuzzgen_temps.lua: temporaries that stay live over what ends a register: lists of
-- values with '...' and calls, closures, <close>, metamethods that yield, and types that
-- change late.  Its programs are worth running without debug information too
-- (string.dump(f, true)): names keep the slots of variables alive ('liveness').
local seed = tonumber(arg[1]); math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function P (s) out[#out + 1] = s end
P[[
local w = 0
local MT = {}
local function num (v) return type(v) == "table" and v.v or v end
local function O (v) return setmetatable({v = v}, MT) end
for _, e in ipairs{"add", "sub", "mul", "mod", "unm"} do
  MT["__" .. e] = function (a, b) w = w + 1; if w % 5 == 0 and coroutine.isyieldable() then coroutine.yield(w) end
    a, b = num(a), num(b); if e == "unm" then return -a end
    return e == "add" and a + b or e == "sub" and a - b or e == "mul" and (a * b) % 10007 or b ~= 0 and a % b or 1 end
end
MT.__lt = function (a, b) return num(a) < num(b) end
MT.__le = function (a, b) return num(a) <= num(b) end
MT.__concat = function (a, b) return tostring(num(a)) .. "." .. tostring(num(b)) end
MT.__index = function (t, k) if k == "z" then return t.v end return num(k) end
local M = {}
function M.at (self, k) local r = self.a; local q = r[k]; return q end
function M:sq (x) return x * x % 97 end
local base = {bias = 3}
local CL = {__index = function (o, k) local m = M[k]; if m then return m end; return base[k] end}
local function obj (a) return setmetatable({a = a, n = 1.5, i = 3}, CL) end
local function one (x) return x end
local function two (x, y) return y, x end
local function none () end
local function mix (a, b) local r = a * 2; if r > b then return r - b end; local q = b - a; return q * 2 + r end
local function wrap (a, b) return mix(a + 1, b) - mix(b, a + 2) end
local floor, max, sqrt = math.floor, math.max, math.sqrt
local function S (v) v = num(v); if type(v) == "table" then return "table" end
  if math.type(v) == "float" then return string.format("%.10g", v) end return tostring(v) end
]]
local vars = {"a", "b", "c", "i"}
local depth = 0
local function E (d)
  d = d or 2
  local k = d <= 0 and R(6) or R(24)
  if k <= 3 then return pick(vars) end
  if k == 4 then return tostring(R(9)) end
  if k == 5 then return "t[i]" end
  if k == 6 then return pick{"o.n", "o.i", "o.bias", "u[" .. pick(vars) .. " % 40 // 1 | 0]"} end
  if k <= 14 then return "(" .. E(d - 1) .. pick{" + ", " - ", " * ", " + "} .. E(d - 1) .. ")" end
  if k == 15 then return "(" .. E(d - 1) .. " % " .. R(3, 90) .. ")" end
  if k == 16 then return "(...)" end
  if k == 17 then return "mix(" .. E(d - 1) .. ", " .. E(d - 1) .. ")" end
  if k == 18 then return "wrap(" .. pick(vars) .. ", " .. E(d - 1) .. ")" end
  if k == 19 then return "o:sq(" .. E(d - 1) .. " % 50)" end
  if k == 20 then return "o:at(i)" end
  if k == 21 then return "(" .. E(d - 1) .. " < " .. E(d - 1) .. " and " .. E(d - 1) .. " or " .. E(d - 1) .. ")" end
  if k == 22 then return "one(" .. E(d - 1) .. ")" end
  if k == 23 then return "-" .. pick(vars) end
  return "(i + " .. R(0, 5) .. ")"
end
local function K () return pick{"i", "i + " .. R(5), "(i * 2) % 40 + 1", "i % 7 + 1", "(i + " .. R(4) .. ") % 40"} end
local function L () return pick{"a", "b", "c", "u[" .. K() .. "]", "u[" .. K() .. "]", "o.i", "o.n"} end
local ST
local function B (d) for _ = 1, R(2) do ST(d) end end
function ST (d)
  local k = R(22)
  if k <= 5 then P(pick{"a", "b", "c"} .. " = (" .. E(3) .. ") % " .. R(50, 5000))
  elseif k <= 7 then P("u[" .. K() .. "] = " .. pick{E(2), "i + " .. R(9), pick(vars)})
  elseif k == 8 then P(L() .. ", " .. L() .. " = " .. E(1) .. ", ...")
  elseif k == 9 then P(L() .. ", " .. L() .. ", " .. L() .. " = " .. E(1) .. ", " .. E(1) .. ", " .. pick{"...", "two(a, i)", "one(b)", E(2)})
  elseif k == 10 then P(L() .. ", " .. L() .. " = " .. pick{"two(" .. E(1) .. ", b)", E(1) .. ", " .. E(1) .. ", " .. E(1), "(two(i, a))"})
  elseif k == 11 then P("do local p, q = " .. E(1) .. ", " .. E(2) .. "; ") B(d - 1) P("a = (p + q) % 1000 end")
  elseif k == 12 and d > 0 then P("if " .. E(1) .. pick{" < ", " <= ", " > "} .. E(1) .. " then") B(d - 1) if R(2) == 1 then P"else" B(d - 1) end P"end"
  elseif k == 13 and d > 0 then P("for j = " .. R(3) .. ", " .. R(4, 7) .. " do b = (b + j * " .. pick(vars) .. ") % 997") B(d - 1) P"end"
  elseif k == 14 then P("s[#s % 50 + 1] = S(" .. E(1) .. ") .. ':' .. S(" .. E(1) .. ")")
  elseif k == 15 then P("s = {S(" .. E(1) .. "), S(" .. E(1) .. "), S(" .. E(1) .. "), " .. pick{"...", "two(a, b)", "S(c)"} .. "}")
  elseif k == 16 then P("c = select('#', " .. E(1) .. ", " .. E(1) .. ", " .. pick{"...", "two(a, b)", "none()"} .. ") + " .. pick(vars))
  elseif k == 17 then P("do local f = a; local g = function (x) f = f + x; return f end; a = f * 2; f = f + 1; b = g(" .. E(1) .. ") % 1000 + f % 10 end")
  elseif k == 18 then P("do local h <close> = setmetatable({}, {__close = function () c = c + 1 end}); a = (" .. E(2) .. ") % 1000 end")
  elseif k == 19 then P("if i % " .. R(5, 13) .. " == 0 then local x, y = " .. E(1) .. ", collectgarbage('step') end")
  elseif k == 20 then P("a, b = b, a") 
  elseif k == 21 then P("if i % 11 == 0 then s = {S(a) .. '|' .. S(b) .. '|' .. S(c)} print(s[1]) end")
  else P("b = floor(num(" .. E(1) .. ") % 1000) + max(num(" .. E(1) .. ") % 9, i % 5)") end
end
local nf = R(1, 2)
for f = 1, nf do
  P("local function f" .. f .. " (n, t, u, o, ...)")
  P("local a, b, c, s = " .. pick{"1, 2, 3", "1.5, 2, 3", "1, 2.5, 0"} .. ", {}")
  P("for i = 1, n do")
  for _ = 1, R(3, 7) do ST(2) end
  P("a = a % 100003; b = b % 100003; c = c % 100003")
  P("end")
  P("return a, b, c, s[1], s[2], s[3] end")
end
P[[
local function dump (u) local r = {} for i = 1, 45 do r[i] = S(rawget(u, i)) end return table.concat(r, " ") end
local function run (f, k)
  local t, u = {}, {}
  for i = 0, 60 do t[i] = i * 3 % 17 + 1; u[i] = i end
  if k == 4 then t[33] = 2.5 elseif k == 5 then t[21] = O(5) elseif k == 6 then u[9] = O(7); t[30] = O(3)
  elseif k == 7 then t[17] = "4" elseif k == 8 then t[29] = false elseif k == 9 then for i = 0, 60 do t[i] = t[i] + 0.5 end end
  local ok = {}
  w = 0
  local va = k % 3 == 0 and 7 or k % 3 == 1 and 2.25 or i
  local function go () return pcall(f, 40, t, u, obj(t), va or 3, k) end
  local co = coroutine.wrap(function () local r = table.pack(go()); return "done", r end)
  local x, r repeat x, r = co() until x == "done"
  for i = 1, r.n do r[i] = S(r[i]) end
  print(k, w, table.concat(r, " ")); print(dump(u))
end
]]
for f = 1, nf do P("for k = 1, 10 do run(f" .. f .. ", k) end") end
io.write(table.concat(out, "\n"), "\n")
