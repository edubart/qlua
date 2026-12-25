-- testes-jit/fuzzgen_mix.lua SEED > prog.lua
-- The programs of fuzzgen_gc, fuzzgen_coro and fuzzgen_hook by turns (seed % 3),
-- their classes made '__index' functions of several shapes, and with calls of
-- methods and operators of objects behind such functions in the functions they
-- generate: these meet collections, yields, errors and hooks everywhere.
local seed, _, P = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local which = ({"gc", "coro", "hook"})[seed % 3 + 1]
local dir = arg[0]:match("^(.*)/") or "."
local buf = {}
local env = setmetatable({print = function (...) buf[#buf + 1] = table.concat({...}, "\t") .. "\n" end,
  arg = {[0] = arg[0], tostring(seed // 3 + 1)}, io = setmetatable({write = function (...) for _, s in ipairs{...} do buf[#buf + 1] = tostring(s) end end}, {__index = io})}, {__index = _G})
function env.dofile(f) return assert(loadfile(f, "t", env))() end
assert(loadfile(dir .. "/fuzzgen_" .. which .. ".lua", "t", env))(env.arg[1])
local s = table.concat(buf)
math.randomseed(seed * 31 + 7)
local shapes = {
  "function (t, k) return $[k] end",
  "function (t, k) local v = $[k]; if v ~= nil then return v end; return nil end",
  "function (t, k) local v = $[k]; if v then return v end; for i = 1, 2 do local w = $[i] if w then return w end end end",
  "function (t, k) local c = $; return c[k], 1 end",
  "function (t, k, x) if x then return x end; return (rawget($, k)) end",
  "function (...) local t, k = ...; return $[k] end",
}
local function fn (n) return (P(shapes):gsub("%$", n)) end
s = s:gsub("(%w+)%.__index = (%w+)([;%s])", function (m, n, e) if m == n then return m .. ".__index = " .. fn(n) .. e end end)
-- objects of every program: 'ZO:v(x)' gives x
local pre = [[
local ZC = {}; function ZC.v (s, x) s.n = s.n + 1; return x end
function ZC.me (s, a, b) local l = a; return s end
local ZM; ZM = {__index = @F, __add = function (a, b) return a end, __len = function (a) return a.n end, __unm = function (a) return a:me(1) end}
local ZO = setmetatable({n = 0}, ZM); ZO.o = setmetatable({n = 0, o = ZO}, ZM)
]]
pre = pre:gsub("@F", (fn("ZC"):gsub("%%", "%%%%")))
local k = 0
local forms = {"ZO:v(%s)", "ZO.o:me():v(%s)", "(ZO + 1):v(%s)", "(-ZO):me(1, 2):v(%s)", "ZO:v(ZO.o:v(%s))"}
local body = s:gsub("(\n[ ]+local %w+ = )([%w_]+)(;?\n)", function (a, e, z)
  k = k + 1
  if e == "nil" or e == "function" or math.random(3) == 1 then return end
  return a .. P(forms):format(e) .. z
end)
s = pre .. body
if load(s) then io.write(s) else io.write(pre .. table.concat(buf)) end
