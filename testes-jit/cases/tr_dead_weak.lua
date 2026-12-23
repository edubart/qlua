-- tier 2, the self-check: a dead slot whose last pending copy goes in 'fixup' keeps no
-- claim (fuzzgen_temps.lua, seed 950044)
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

local function f1 (n, t, u, o, ...)
local a, b, c, s = 1, 2.5, 0, {}
for i = 1, n do
s[#s % 50 + 1] = S((a + c)) .. ':' .. S(o.bias)
u[(i * 2) % 40 + 1] = 8
a = (4) % 1471
o.i, c = (i + 1), ...
s = {S((b % 49)), S((a + u[a % 40 // 1 | 0])), S((c * o.i)), ...}
a = a % 100003; b = b % 100003; c = c % 100003
end
return a, b, c, s[1], s[2], s[3] end
local function f2 (n, t, u, o, ...)
local a, b, c, s = 1, 2.5, 0, {}
for i = 1, n do
b = floor(num(wrap(b, t[i])) % 1000) + max(num(wrap(c, 5)) % 9, i % 5)
c, b, u[(i * 2) % 40 + 1] = 7, o:at(i), (c + (u[b % 40 // 1 | 0] * b))
c = ((((b + o.i) % 67) + ((b < t[i] and o.bias or t[i]) + (t[i] - a)))) % 1348
for j = 2, 4 do b = (b + j * i) % 997
b = (b) % 2497
end
a = a % 100003; b = b % 100003; c = c % 100003
end
return a, b, c, s[1], s[2], s[3] end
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

for k = 1, 10 do run(f1, k) end
for k = 1, 10 do run(f2, k) end
