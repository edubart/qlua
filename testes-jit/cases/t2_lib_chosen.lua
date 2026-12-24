-- a library function that is called by its fast version in a region: the address in
-- the code is of the function that was seen when the call was chosen ('cfn', ljit_r_tr.c)
local OUT, rmath = {}, math
local function canon(x)
  if rmath.type(x) == "float" then return x ~= x and "nan" or string.format("%.17g", x) end
  local t = type(x)
  if t == "function" or t == "table" or t == "thread" then return t end
  return tostring(x)
end
local function out(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = canon(t[i]) end
  OUT[#OUT + 1] = table.concat(t, ",")
end
local function trace(m)
  return (debug.traceback(canon(m), 2):gsub("0x%x+", "PTR"):gsub("\n%s*", "|"):gsub("%[C%]: in %?.*", ""))
end
local function mine(a, b) return (a or 0) * 0.5 + 1, b end
local names = {"floor", "sqrt", "abs", "max", "min", "sin", "ceil", "fmod", "type"}
local function lib(extra)          -- like 'math', of some size
  local t = {num = 1.5, int = 3}
  for _, k in ipairs(names) do t[k] = math[k] end
  for q = 1, extra or 0 do t["x" .. q] = q end
  return t
end
local function env(extra)
  local E = {math = lib(extra), M = lib(), type = type, setmetatable = setmetatable, rawset = rawset, debug = debug,
             collectgarbage = collectgarbage, coroutine = coroutine, pcall = pcall, val = 2, mine = mine, print = print}
  for q = 1, extra or 0 do E["g" .. q] = q end
  E._G = E
  return E
end

local SRC1 = [==[
local _ENV, U = ...; local g = 0
local function setenv(e) _ENV = e end
local function set() math = OTHER end
do
L1 = function(x, y, i) local a, b, c, d, t = x, y, x, y, T
    b = math.sqrt(math.abs(a))
    c = math.abs(a)
    if i % 5 == 0 then return U.min(x, y, -1.5) end
    return b end end
do local _ENV = _ENV
L2 = function(x, y, i) local a, b, c, d, t = x, y, x, y, T
    d = math.abs(d)
    return b end end
return function(n, at, what, other, late)
  OTHER = other; local a, b, c, d, t = 0.5, 1.25, 0.5, 0.0, T
  for i = 1, n do
    b = a * 0.5 + L1(a, c, i)
    b = a * 0.5 + c
    b = math.floor(a)
    math.int = math.int + 1
    if i == at then math.int = i end
    d = c * 0.5 + b
    for j = 1, 6 do
    c = U.abs(d)
    a = U.floor(b)
    if j == 4 then break end end
    a = M.floor(b)
    if i == at + 2 and late then math.floor = 5 end
    if late then OUTF(i, a, b, c, d, g, val, t.x) end
  end
  return a, b, c, d, val, g
end
]==]
local SRC2 = [==[
local _ENV, U = ...; local g = 0
local function setenv(e) _ENV = e end
local function set() math = OTHER end
do
L1 = function(x, y, i) local a, b, c, d, t = x, y, x, y, T
    b = U.sin(c)
    d = M.sin(c)
    return math.abs(a) end end
do
L2 = function(x, y, i) local a, b, c, d, t = x, y, x, y, T
    c = math.floor(d)
    if i % 5 == 0 then return ((math.type(x) == 'float') and y or 1) end
    return b end end
do
L3 = function(x, y, i) local a, b, c, d, t = x, y, x, y, T
    c = M.min(c, c, 2.0)
    d = U.max(d, c)
    if i % 5 == 0 then return math.sqrt(math.abs(x)) end
    return math.floor(a) end end
return function(n, at, what, other, late)
  OTHER = other; local a, b, c, d, t = -1.5, 0.5, 2.0, 1.25, T
  for i = 1, n do
    a = ((math.type(d) == 'float') and b or 1)
    if i % 2 == 0 then
    d = t.x + math.num
    else
    a = M.sqrt(M.abs(b))
    end
    d = math.sin(a)
    c = c * 0.5 + L2(c, i, i)
    if i == at and late then math = setmetatable({}, {__index = function(t, k) return what end}) end
    b = (i % 3 == 0 and U or M).floor(c)
    b = U.min(c, a, -1.5)
    a = math.sqrt(math.abs(b))
    d = math.max(b, d)
    c = ((math.type(a) == 'float') and c or 1)
    if i == at + 2 and late then math = nil end
    if late then OUTF(i, a, b, c, d, g, val, t.x) end
  end
  return a, b, c, d, val, g
end
]==]
for it = 1, 60 do
  local late = it % 4 == 0
  if it % 4 == 1 then
    F = {}
    for f, src in ipairs{SRC1, SRC2} do
      local E = env((it // 4) % 3 * 9); E.OUTF = out; E.T = {x = 1.5, 1, 2, 3, 4}; E.ENV2 = env(it % 5)
      E.ENV2.T = E.T; F[f] = load(src, '=f' .. f, 't', E)(E, lib(it % 3))
    end
  end
  local what = ({math.abs, mine, math.floor, math.sin, 7, false})[it // 4 % 6 + 1]
  local o = it // 4 % 5
  local other = o == 0 and env(3) or o == 1 and lib(o) or o == 2 and {floor = mine, abs = math.sin} or o == 3 and 7 or setmetatable({}, {__index = lib()})
  for f = 1, 2 do
    out(it, f, xpcall(F[f], trace, 45, it % 45 + 1, what, other, late))
    debug.sethook()
  end
end
print(table.concat(OUT, '\n'))
