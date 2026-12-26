-- testes-jit/fuzzgen_call.lua SEED [NSTMTS]: random program exercising call
-- shapes (fixed/vararg/self/tail/method/__call/C/intrinsic callees, too
-- few/many arguments, result adjustment, B=0/C=0 chains, pcall, coroutines
-- with yields inside callees, debug.getinfo of callees).  Deterministic:
-- no value derived from an address, a hash order or a border is printed.
local seed, nst = tonumber(arg[1]) or 1, tonumber(arg[2]) or 30
local _, R, pick = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local out = {}
local function w(s) out[#out + 1] = s end
w([[
local Y = function(...) if coroutine.isyieldable() then return coroutine.yield(...) end return ... end
local function show(...)
  local n = select("#", ...)
  local t = {}
  for i = 1, n do
    local v = select(i, ...)
    local ty = math.type(v) or type(v)
    if ty == "table" or ty == "function" or ty == "thread" then t[i] = ty
    elseif ty == "float" then t[i] = string.format("%.17g", v)
    elseif ty == "string" then t[i] = string.format("%q", (v:gsub("%f[%w]0[x0]%x%x%x%x+", "ADDR")))
    else t[i] = tostring(v) end
  end
  print(n, (table.concat(t, ","):gsub("%f[%w]0[x0]%x%x%x%x+", "ADDR")))
end
local function info(lv)
  local t = debug.getinfo(lv + 1, "nlt")
  return tostring(t.name) .. "/" .. t.namewhat .. "/" .. t.currentline .. "/" .. tostring(t.istailcall)
end
local F = {}
F[1] = function() end
F[2] = function(a) return a end
F[3] = function(a, b) return b, a end
F[4] = function(a, b, c) return a, b, c, Y(a) end
F[5] = function(...) return ... end
F[6] = function(...) return select("#", ...), ... end
F[7] = function(a, ...) return a, Y(...) end
F[8] = function(a, b, ...t) return t.n, b, t[1], t[2] end
F[9] = function(a, ...t) local tt = t; return #tt, a end
F[10] = function(a) return info(1), a end
F[11] = function(a, b) return F[5](b, a) end
F[12] = function(...) return F[6](...) end
F[13] = function(a, b, c, d) return F[3](a, b) end
F[14] = function(a) return F[10](a) end
F[15] = function(n, ...) if type(n) ~= "number" or not (n > 0 and n <= 40) then return ... end return F[15](n - 1, ...) end
local function self_(n, a) if type(n) ~= "number" or not (n > 0 and n <= 40) then return a, info(1) end local r, s = self_(n - 1, a); return r, s end
F[16] = self_
F[17] = setmetatable({}, {__call = function(self, a, b) return b, a, Y(a) end})
F[18] = setmetatable({}, {__call = F[17]})
F[19] = select
F[20] = math.max
F[21] = string.byte
F[22] = math.floor
F[23] = math.sqrt
F[24] = math.abs
F[25] = string.char
F[26] = type  -- not tostring: tostring({}) is an address, which string.byte etc. would print
F[27] = function(a, b) error(a, b) end
F[28] = function(...) local x <close> = setmetatable({}, {__close = function() Y("c") end}); return ... end
F[29] = function(a, b) local f = function() return a end; return f(), b end
F[30] = function(a) return a.x.y end
F[31] = function(a) return (a + 1) end
F[32], F[33], F[34] = table.unpack, table.concat, table.remove
F[35], F[36], F[37] = table.insert, setmetatable, string.lower
local obj = {m = function(self, a, b) return a, b, info(1) end, F = F}
-- library functions under their own names (the inline builtins pick
-- their sites by name, ljit_r_lib.c), as upvalues and fields
local floor, ceil, abs, sqrt, tointeger = math.floor, math.ceil, math.abs, math.sqrt, math.tointeger
local sin, cos, tan, asin, acos, atan = math.sin, math.cos, math.tan, math.asin, math.acos, math.atan
local exp, log, min, max, fmod, ult = math.exp, math.log, math.min, math.max, math.fmod, math.ult
local byte, sub, char = string.byte, string.sub, string.char
]])
local NAMED = {"floor", "ceil", "abs", "sqrt", "tointeger", "sin", "cos", "tan",
  "asin", "acos", "atan", "exp", "log", "min", "max", "fmod", "ult", "math.floor",
  "math.ceil", "math.abs", "math.sqrt", "math.tointeger", "math.type", "math.sin",
  "math.cos", "math.tan", "math.asin", "math.acos", "math.atan", "math.exp",
  "math.log", "math.min", "math.max", "math.fmod", "math.ult", "byte", "sub",
  "char", "string.byte", "string.sub", "string.char", "type", "select",
  -- called through their own code
  "rawequal", "rawlen", "rawget", "next", "tonumber", "pcall", "string.find", "string.reverse", "table.pack", "coroutine.wrap"}
local NF = 31
local ATOMS = {"1", "2", "0", "-1", "2.5", "-0.0", "0/0", "1e300", "math.mininteger", "math.maxinteger",
  "'s'", "'abc'", "''", "nil", "true", "false", "{}", "'10'", "255", "256", "3", "-3", "2^53", "2^63",
  "-2.5", "0.5", "7", "-7", "1/0", "-1/0", "-2^63", "'4'", "3.0", "-(0/0)"}
local function args(depth)
  local n = R(0, 4)
  local t = {}
  for i = 1, n do
    if depth < 2 and R(5) == 1 then t[i] = "F[" .. R(NF) .. "](" .. args(depth + 1) .. ")"
    else t[i] = pick(ATOMS) end
  end
  if depth < 2 and R(4) == 1 then t[#t + 1] = "F[" .. R(NF) .. "](" .. args(depth + 1) .. ")" end
  return table.concat(t, ", ")
end
local function callee()
  local k = R(12)
  if k >= 11 then return pick(NAMED) end
  if k == 1 then return "obj:m" end
  if k == 2 then return "obj.F[" .. R(NF) .. "]" end
  if k == 3 then local i = R(NF); return "f" .. i end
  return "F[" .. R(NF) .. "]"
end
local function call() return callee() .. "(" .. args(0) .. ")" end
w("local function body(it)\n")
for i = 1, NF do w("  local f" .. i .. " = F[" .. i .. "]\n") end
for s = 1, nst do
  local k = R(8)
  local c = call()
  w("  do local ok, e = pcall(function()\n")
  if k == 1 then w("  do local a, b, c = " .. c .. "; show(a, b, c) end\n")
  elseif k == 2 then w("  show(" .. c .. ")\n")
  elseif k == 3 then w("  do local a = " .. c .. "; show(a) end\n")
  elseif k == 4 then w("  show(select('#', " .. c .. "))\n")
  elseif k == 5 then w("  do local t = {" .. c .. "}; show(#t) end\n")
  elseif k == 6 then w("  " .. c .. "\n")
  elseif k == 7 then w("  show((function(...) return " .. c .. " end)(1, 2))\n")
  else w("  do local x = " .. c .. "; local y = " .. call() .. "; show(x, y) end\n") end
  w("  end); if not ok then show('E', e) end end\n")
end
w("end\n")
w([[
for it = 1, 3 do
  show(pcall(body, it))
  local co = coroutine.wrap(function(...) return pcall(body, ...) end)
  local r = table.pack(co(it))
  local n = 0
  while r[1] ~= true and r[1] ~= false and n < 200 do n = n + 1; r = table.pack(co(n)) end
  show(table.unpack(r, 1, r.n))
end
]])
io.write(table.concat(out))
