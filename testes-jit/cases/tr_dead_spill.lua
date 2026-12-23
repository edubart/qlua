-- tier 2, the self-check with LUA_JIT_T2REGS=0 (mode r0): a type claimed for, and a
-- guard on, a dead slot after 'spill'.  Reduced from fuzzgen_temps.lua, seed 1368
local MT = {}
local function num (v) return type(v) == "table" and v.v or v end
local function O (v) return setmetatable({v = v}, MT) end
for _, e in ipairs{"add", "sub", "mul", "mod", "unm"} do
  MT["__" .. e] = function (a, b) w = w + 1;
    return e == "add" and a + b or e == "sub" and a - b or e == "mul" and (a * b) % 10007 or b ~= 0 and a % b or 1 end
end
local M = {}
function M.at (self, k) local r = self.a;
local q = r[k];
return q end
local CL = {__index = function (o, k) local m = M[k];
if m then return m end;
return base[k] end}
local function obj (a) return setmetatable({a = a, n = 1.5, i = 3}, CL) end
local function mix (a, b) local r = a * 2;
return q * 2 + r end
local function S (v) v = num(v);
  if math.type(v) == "float" then return string.format("%.10g", v) end return tostring(v) end
local function f1 (n, t, u, o, ...)
local a, b, c, s = 1.5, 2, 3, {}
for i = 1, n do
do local h <close> = setmetatable({}, {__close = function () c = c + 1 end});
a = (((t[i] * a) * (8 - b))) % 1000 end
if o:at(i) > (c + o.i) then
end
end
return a, b, c, s[1], s[2], s[3] end
local function f2 (n, t, u, o, ...)
for i = 1, n do
if (t[i] + b) < o:sq(o.i % 50) then
do local h <close> = setmetatable({}, {__close = function () c = c + 1 end});
a = (o.bias) % 1000 end
for j = 2, 5 do
do local h <close> = setmetatable({}, {__close = function () c = c + 1 end});
a = ((o:at(i) % 68)) % 1000 end
end
end
end
return a, b, c, s[1], s[2], s[3] end
local function dump (u) local r = {} for i = 1, 45 do
r[i] = S(rawget(u, i)) end return table.concat(r, " ") end
local function run (f, k)
  local t, u = {}, {}
  for i = 0, 60 do
t[i] = i * 3 % 17 + 1;
u[i] = i end
  if k == 4 then t[33] = 2.5 elseif k == 5 then t[21] = O(5) elseif k == 6 then u[9] = O(7);
  elseif k == 7 then t[17] = "4" elseif k == 8 then t[29] = false elseif k == 9 then for i = 0, 60 do
t[i] = t[i] + 0.5 end end
  local function go () return pcall(f, 40, t, u, obj(t), va or 3, k) end
  local co = coroutine.wrap(function () local r = table.pack(go());
return "done", r end)
  local x, r repeat x, r = co() until x == "done"
  for i = 1, r.n do
r[i] = S(r[i]) end
end
for k = 1, 10 do
run(f1, k) end
for k = 1, 10 do
run(f2, k) end
print("done")
