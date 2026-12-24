-- fuzzgen_dead.lua: what open and tail calls of builtins leave in dead slots, shown by a hook set
-- late in a hot loop (no collection: it clears them).  usage: lua fuzzgen_dead.lua SEED
local seed = tonumber(arg[1]); math.randomseed(seed); local R = math.random
local function pick(t) return t[R(#t)] end
print[[collectgarbage("stop")
local STRIPPED = debug.getinfo(1, "l").currentline < 0  -- (without names all are "(temporary)", and right)
local abs, sin, max, floor, sqrt, fmod, assert, ceil, min = math.abs, math.sin, math.max, math.floor, math.sqrt, math.fmod, assert, math.ceil, math.min
local function count(...) return select("#", ...) end
local function c(x) local t = math.type(x) return t == "float" and string.format("%a", x) or t and tostring(x) or type(x) == "function" and "fn" .. (debug.getinfo(x, "S").linedefined) or type(x) == "string" and x or type(x) end
local n = 0
local function hook(e, l) n = n + 1; if n > 4 then debug.sethook() return end
  local r = {e, tostring(l)}
  for k = 1, 250 do local a, b = debug.getlocal(2, k); if not a then break end if STRIPPED or a ~= "(temporary)" then r[#r + 1] = a:sub(1, 5) .. "=" .. c(b) end end
  print(table.concat(r, " ")) end
local function p9(a, b, c, d, e, f, g, h, x) return x end
local seth = debug.sethook]]
local F1 = {"abs", "sin", "floor", "sqrt", "ceil"}
local function v() return pick{"a", "b", "i", "a", "b", "1", "2.5", "7"} end
local function e(d)
  if d == 0 then return v() end
  local r = R(8)
  if r <= 3 then return pick(F1) .. "(" .. e(d - 1) .. ")" end
  if r == 4 then return "max(" .. v() .. ", " .. e(d - 1) .. ")" end
  if r == 5 then return "min(" .. v() .. ", " .. v() .. ", " .. e(d - 1) .. ")" end
  if r == 6 then return "fmod(" .. e(d - 1) .. ", 3)" end
  if r == 7 then return "L" .. R(4) .. "(" .. v() .. ", " .. e(d - 1) .. ")" end
  return "(" .. e(d - 1) .. " % " .. v() .. ")"
end
for k = 1, 4 do
  local function s() local r = e(R(1, 3)):gsub("%f[%w]i%f[%W]", "a"):gsub("L(%d)", function(x) return tonumber(x) < k and "L" .. x or "max" end) return r end
  print("local function L" .. k .. "(a, b) " .. pick{"local p, q, r = a, b, 1; ", "", "if a > b then return " .. s() .. " end "} .. "return " .. s() .. " end")
end
print("local function f(n, at, h) local a, b = 1, 2.5; for i = 1, n do")
for _ = 1, R(1, 4) do print(pick{"a", "b"} .. " = " .. pick{"p9(1, 2, 3, 4, 5, 6, 7, 8, ", "max(1, 2, ", "p9(1, 2, 3, 4, 5, 6, 7, i, ", "count(1, 2, 3, 4, 5, 6, 7, 8, 9, ", "("} .. e(R(1, 3)) .. ")") end
print("if i == at then seth(h, " .. pick{"'l'", "'l'", "'', 1"} .. ") end")
for _ = 1, R(1, 4) do print(pick{"a", "b"} .. " = " .. pick{"p9(1, 2, 3, 4, 5, 6, 7, 8, ", "max(1, 2, ", "p9(1, 2, 3, 4, 5, 6, 7, i, ", "count(1, 2, 3, 4, 5, 6, 7, 8, 9, ", "("} .. e(R(1, 3)) .. ")") end
print("a = a % 1000 + 1 b = b % 77.5 end return a, b end")
print("for k = 1, 60 do n = 0; print(pcall(f, 20 + k, k % 3 == 0 and k // 2 or -1, hook)); debug.sethook() end")
