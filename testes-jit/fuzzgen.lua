-- fuzzgen.lua (ported from design-semantics/fuzz/gen.lua): random Lua 5.5
-- program generator for interpreter-vs-JIT differential testing (fuzz.sh).
-- usage: lua fuzzgen.lua SEED [NSTMTS] > prog.lua
-- Programs TERMINATE: loops break after <= 7 iterations, while loops run <= 3,
-- there is no recursion, and every stored value passes through cap() so
-- strings cannot double in nested loops (s = s .. s).
-- Programs are deterministic, never print addresses, catch every error
-- (so error MESSAGES, including variable names and line numbers, are part of
-- the compared output) and run their body in a hot loop so that a JIT with
-- any threshold compiles them.  Value pool deliberately includes the values
-- that split fast paths from slow paths: int/float extremes, -0.0, nan, inf,
-- numeric strings (coercion), non-numeric strings, nil, booleans, tables with
-- and without arithmetic/compare/index/len/concat/call metamethods.
local seed = tonumber(arg[1]) or 1
local NST = tonumber(arg[2]) or 40
math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end

local consts = {"0", "1", "-1", "2", "3", "7", "-3", "255", "1000",
  "math.maxinteger", "math.mininteger", "(math.maxinteger - 1)",
  "0.0", "-0.0", "0.5", "-2.5", "1e308", "(1/0)", "(-1/0)", "(0/0)", "2^53", "-(2^63)",
  '"10"', '"0x1F"', '" 3.5 "', '"abc"', '""', "nil", "true", "false",
  "MT()", "PT()", "{}", "{1,2,3}"}
local binops = {"+", "-", "*", "/", "//", "%", "^", "&", "|", "~", "<<", ">>", "..",
  "==", "~=", "<", "<=", ">", ">=", "and", "or"}
local NV = 8
local function var() return "v" .. R(NV) end
local function atom()
  local r = R(10)
  if r <= 5 then return var() elseif r <= 9 then return pick(consts) else return "t[" .. R(4) .. "]" end
end
local function expr(d)
  d = d or 0
  local r = R(12)
  if d > 2 or r <= 3 then return atom() end
  if r <= 8 then return "(" .. expr(d + 1) .. " " .. pick(binops) .. " " .. expr(d + 1) .. ")" end
  if r == 9 then return "(" .. pick{"- ", "~ ", "not ", "# "} .. expr(d + 1) .. ")" end
  if r == 10 then return "f" .. R(3) .. "(" .. expr(d + 1) .. ", " .. expr(d + 1) .. ")" end
  if r == 11 then return "(" .. expr(d + 1) .. ")[" .. expr(d + 1) .. "]" end
  return "sel(" .. R(3) .. ", " .. expr(d + 1) .. ", " .. expr(d + 1) .. ")"
end
-- tier-2 kernel: a numeric loop over locals only (int/float mixes, type
-- changes, extremes, mod/idiv by registers, early exits)
local numk = {"0", "1", "-1", "2", "3", "7", "-3", "0.5", "-2.5", "0.0", "-0.0",
  "1e308", "(1/0)", "(0/0)", "MX", "MN", "2^53", "9007199254740993", "(MX - 1)"}
local numops = {"+", "-", "*", "/", "//", "%", "&", "|", "~", "<<", ">>", "+", "*", "-"}
local function nexpr(d)
  local r = R(8)
  if d > 1 or r <= 3 then
    if R(3) == 1 then return pick(numk) end
    return pick{"a", "b", "c", "n"}
  end
  if r == 4 then return "(- " .. nexpr(d + 1) .. ")" end
  return "(" .. nexpr(d + 1) .. " " .. pick(numops) .. " " .. nexpr(d + 1) .. ")"
end
local function ncmp()
  return nexpr(1) .. " " .. pick{"<", "<=", "==", "~=", ">", ">="} .. " " .. nexpr(1)
end
local function kernel()
  local s = {"do local MX, MN = math.maxinteger, math.mininteger; local a, b, c = " .. pick(numk) .. ", " .. pick(numk) .. ", " .. pick(numk) .. "; local n = 0; "}
  local hdr = R(3)
  if hdr == 1 then s[#s + 1] = "while n < " .. R(9) .. " do "
  elseif hdr == 2 then s[#s + 1] = "for i = " .. pick{"1", "-3", "0.5", "MX - 3", "a"} .. ", " ..
    pick{"5", "2.5", "MX", "-1", "b"} .. ", " .. pick{"1", "2", "-1", "0.25"} .. " do if n > 8 then break end; "
  else s[#s + 1] = "repeat " end
  for _ = 1, R(4) do
    local k = R(6)
    if k <= 3 then s[#s + 1] = pick{"a", "b", "c"} .. " = " .. nexpr(0) .. "; "
    elseif k == 4 then s[#s + 1] = "if " .. ncmp() .. " then " .. pick{"a", "b", "c"} .. " = " .. nexpr(0) .. " end; "
    elseif k == 5 then s[#s + 1] = "if " .. ncmp() .. " then break end; "
    else s[#s + 1] = pick{"a", "b", "c"} .. " = " .. pick{"a", "b", "c"} .. "; " end
  end
  s[#s + 1] = "n = n + 1; "
  if hdr == 3 then s[#s + 1] = "until n >= " .. R(9) .. "; " else s[#s + 1] = "end; " end
  s[#s + 1] = "out(a, b, c, n) end"
  return table.concat(s)
end

local function stmt(d)
  local r = R(16)
  if r >= 15 then return kernel() end
  if r <= 5 then return var() .. " = cap(" .. expr() .. ")" end
  if r == 6 then return "t[" .. expr(2) .. "] = cap(" .. expr() .. ")" end
  if r == 7 then return "out(" .. expr() .. ")" end
  if r == 8 and d < 2 then
    return "do local g" .. d .. " = 0; for i = " .. pick{"1", "-2", var(), "0.5", "math.maxinteger - 2"} .. ", " ..
      pick{"3", "1", "-1", var(), "2.5", "math.maxinteger"} .. ", " .. pick{"1", "-1", "2", "0.75", var()} ..
      " do g" .. d .. " = g" .. d .. " + 1; if g" .. d .. " > 6 then break end; " .. var() .. " = i; " .. stmt(d + 1) .. " end end"
  end
  if r == 9 and d < 2 then
    return "if " .. expr() .. " then " .. stmt(d + 1) .. " else " .. stmt(d + 1) .. " end"
  end
  if r == 10 and d < 2 then
    return "do local c = 0; while c < " .. R(4) .. " do c = c + 1; " .. stmt(d + 1) .. " end end"
  end
  if r == 11 then return "do local u = cap(" .. expr() .. "); cl[#cl % 4 + 1] = function() return u end end" end
  if r == 12 then return "out(cl[" .. R(4) .. "] and cl[" .. R(4) .. "]())" end
  if r == 13 then return "out(select('#', va(" .. expr() .. ", " .. expr() .. ")))" end
  return "out(" .. var() .. " " .. pick{"<", "<=", "==", "~="} .. " " .. atom() .. ")"
end

local P = {}
local function w(s) P[#P + 1] = s end
w("-- generated by gen.lua seed " .. seed)
w([[
local OUT, N = {}, 0
local function cap(x) if type(x) == "string" and #x > 64 then return x:sub(1, 64) end return x end
local function canon(x)
  local tx = type(x)
  if tx == "number" then
    if x ~= x then return "nan" end
    if math.type(x) == "integer" then return tostring(x) end
    return string.format("%.17g", x) .. (x == 0 and 1/x < 0 and "(-0)" or "")
  elseif tx == "table" then return "tbl" .. tostring(rawget(x, "id"))
  elseif tx == "function" then return "fn" elseif tx == "string" then return string.format("%q", x)
  else return tostring(x) end
end
local function out(...) N = N + 1; local t = table.pack(...); for i = 1, t.n do t[i] = canon(t[i]) end
  OUT[#OUT + 1] = table.concat(t, ",") end
local mt = {}
for _, e in ipairs{"add","sub","mul","div","mod","pow","idiv","band","bor","bxor","shl","shr","concat"} do
  mt["__" .. e] = function(a, b) return e .. "(" .. type(a) .. "," .. type(b) .. ")" end
end
mt.__unm = function() return "unm" end; mt.__bnot = function() return "bnot" end
mt.__len = function() return 42 end; mt.__eq = function() return true end
mt.__lt = function(a, b) return type(a) == "table" end; mt.__le = function(a, b) return type(b) == "table" end
mt.__index = function(t, k) return type(k) == "number" and k * 2 or "idx" end
mt.__call = function(self, a) return a end
local ID = 0
local function MT() ID = ID + 1; return setmetatable({id = ID}, mt) end
local function PT() ID = ID + 1; return {id = ID} end
local function f1(a, b) return a end
local function f2(a, b) if a == nil then return b end return b, a end
local function f3(a, b) return (pcall(function() return a + b end)) end
local function sel(n, ...) return (select(n, ..., nil, nil)) end
local function va(...) return ... end
local function body(it)
  local v1, v2, v3, v4, v5, v6, v7, v8 = 1, 2.5, "7", nil, MT(), -0.0, math.maxinteger, true
  local t = {1, "x", MT(), 4.0}
  local cl = {}
]])
for i = 1, NST do
  w("  do local ok, e = pcall(function() " .. stmt(0) .. " end) if not ok then out('E', e) end end")
end
w([[
  out(v1, v2, v3, v4, v6, v7, v8)
end
for it = 1, (tonumber(arg and arg[1]) or 30) do
  OUT = {}; ID = 0
  body(it)
  if it == 1 or it == 30 then print(it, table.concat(OUT, "\n")) end
end]])
print(table.concat(P, "\n"))
