-- '__lt', '__le' and '__eq' inlined in regions: each way that returns true or
-- false goes where the comparison would (t2.op.cmpto); two tables, and the
-- same one is equal without a call (t2.op.eqtab, t2.op.same).  When the region
-- leaves inside of the function, its return finishes the comparison, in
-- compiled code (t1.mm.cmppost) or in the interpreter (t2_cmpmeta_count.lua)
local calls = 0
local P = {}
P.__lt = function (a, b) return a.k < b.k end
P.__le = function (a, b) if a.k <= b.k then return true end return false end
P.__eq = function (a, b) calls = calls + 1 return a.k == b.k and a.n == b.n end
local function P_ (k) return setmetatable({k = k, n = k % 2}, P) end
local function all (n, f)
  local t, c = {}, {0, 0, 0, 0, 0, 0, 0, 0}
  for i = 1, 20 do t[i] = P_(i * 7 % 11) end
  for i = 1, n do
    local a, b = t[i % 20 + 1], t[i * 3 % 20 + 1]
    if f then f(i, a, b) end
    if a < b then c[1] = c[1] + 1 end
    if a <= b then c[2] = c[2] + i end
    if a == b then c[3] = c[3] + 1 else c[4] = c[4] + i end
    if a ~= b then c[5] = c[5] + 1 end
    if not (a > b) then c[6] = c[6] + 1 end
    local m = a >= b
    c[7] = c[7] + (m and 1 or 2)
    c[8] = c[8] + (a == a and 1 or 0) + ((a < b or a == b) and 1 or 0)
  end
  return table.concat(c, " ")
end
print(all(300), calls)
-- the types of the fields change: exits inside of the functions
print(all(400, function (i, a, b) if i % 50 == 0 then a.k = a.k + 0.5 end end), calls)
print(all(400, function (i, a, b) if i == 300 then a.k, b.k = "x", "y" end
                                  if i == 301 then for _, o in ipairs{a, b} do o.k = 3 end end end)
      == nil, calls)
print(pcall(all, 400, function (i, a, b) if i == 350 then b.k = nil end end))

-- one comparison in each loop, with each kind of jump
local function lt (a, b, n) local s = 0 for i = 1, n do if a < b then s = s + i end end return s end
local function nlt (a, b, n) local s = 0 for i = 1, n do if not (a < b) then s = s + i end end return s end
local function le (a, b, n) local s = 0 for i = 1, n do s = s + (a <= b and i or 1) end return s end
local function eq (a, b, n) local s = 0 for i = 1, n do if a == b then s = s + i else s = s - 1 end end return s end
local function ne (a, b, n) local s = 0 for i = 1, n do if a ~= b then s = s + i end end return s end
local function rep (a, b, n)  -- (a jump back)
  local s = 0
  for i = 1, n do a.k = i % 5 repeat a.k = a.k + 1 s = s + 1 if s > 999 then return s end until b < a end
  return s
end
local function wh (a, b, n)
  local s = 0
  for i = 1, n do a.k = i % 5 while a < b do a.k = a.k + 1 s = s + 1 if s > 999 then return s end end end
  return s
end
local F = {lt, nlt, le, eq, ne, rep, wh}
local function each (n, a, b)
  local r = {}
  for i, f in ipairs(F) do local ok, v = pcall(f, a, b, n) r[i] = tostring(v) end
  print(table.concat(r, " "))
end
for r = 1, 3 do each(80, P_(1), P_(4)) each(80, P_(4), P_(4)) each(80, P_(6), P_(2)) end
local p = P_(3)
for i, f in ipairs{lt, le, eq, ne} do print(i, f(p, p, 90)) end

-- what is no such table
each(20, P_(1), 5) each(20, 5, P_(1)) each(20, P_(1), {}) each(20, {}, P_(1)) each(20, "a", P_(1))
each(20, setmetatable({k = 1, n = 1}, {}), P_(1)) each(20, P_(1), io.stdout) each(20, io.stdout, P_(1))
for r = 1, 3 do each(80, P_(1), P_(4)) end

-- other results, other functions, and one with effects
local function class (lt, le, eq)
  local mt = {__lt = lt, __le = le, __eq = eq}
  return setmetatable({k = 1}, mt), setmetatable({k = 2}, mt), mt
end
local N = 0
for _, f in ipairs{
  function (a, b) return a.k end, function (a, b) return nil end, function (a, b) end,
  function (a, b) return a.k, b.k end, function (...) return ... end,
  function (a, b) return not (a.k < b.k) end, function (a) return a.k == 1 end,
  function (a, b) N = N + 1 return N % 3 == 0 end,
  function (a, b) if a.k > b.k then return false elseif a.k == 1 then return true end return b end,
  function (a, b) local r = a.k < b.k return r end, function (a, b) return rawequal(a, b) end,
  function (a, b) return P.__lt(a, b) end, function (a, b) return true end,
  function (a, b) for i = 1, 3 do if a.k == i then return true end end return false end,
} do
  local a, b, mt = class(f, f, f)
  each(70, a, b) each(70, b, a) print(N)
  mt.__lt = P.__le; mt.__eq = nil; mt.__le = function (a, b) return b.k < 2 end
  each(70, a, b) each(70, b, a)
  setmetatable(b, nil) each(70, a, b) each(70, b, a)
end
-- changed in the middle of the loop, also by the function itself
do
  local a, b, mt = class(P.__lt, P.__le, P.__eq)
  local function f (n)
    local s = 0
    for i = 1, n do
      if i == n - 20 then mt.__lt = function (a, b) return b.k < a.k end end
      if a < b then s = s + i end
      if a == b then s = s + 1000 end
    end
    return s
  end
  print(f(100), f(100), f(100))
  mt.__lt = function (a, b) N = N + 1 if N % 90 == 0 then a.k, b.k = b.k + 0.5, a.k end return a.k < b.k end
  print(f(300), a.k, b.k, N)
end
-- a yield, an error and a hook in the function
do
  local n = 0
  local what
  local function g (a, b) n = n + 1 if n % 40 == 0 then what(n) end return a.k < b.k end
  local a, b = class(g, g, g)
  what = coroutine.yield
  for i, f in ipairs(F) do
    if i < 6 then
      local co, y = coroutine.wrap(function () return "end", f(a, b, 130) end), {}
      for k = 1, 9 do local x, v = co() y[k] = tostring(x) .. tostring(v) if x == "end" then break end end
      print(table.concat(y, " "))
    end
  end
  what = function () error("here") end
  for i = 1, 5 do print(pcall(F[i], a, b, 130)) end
  what = function () error(debug.traceback("tb", 2):gsub("\n%s*%[C%].*", ""), 0) end
  for i = 1, 5 do print(pcall(F[i], a, b, 130)) end
  local lines = 0
  what = function ()
    local k = 0
    debug.sethook(function (e, l) k = k + 1 lines = lines + l if k == 12 then debug.sethook() end end, "l")
  end
  for i = 1, 5 do print(F[i](a, b, 130), n, lines) end
  lines = 0
  what = function ()
    local k = 0
    debug.sethook(function (e, l) k = k + 1 lines = lines * 3 % 1000003 + debug.getinfo(2, "l").currentline
                                  if k == 25 then debug.sethook() end end, "", 1)
  end
  for i = 1, 5 do print(F[i](a, b, 130), n) end
end
-- one function calls the comparison of another class; upvalues of the frame
do
  local Q = {}
  Q.__eq = function (a, b) return a.p == b.p end
  Q.__lt = function (a, b) return a.p < b.p or (a.p == b.p and a.q < b.q) end
  local function Q_ (i, j) return setmetatable({p = P_(i), q = j}, Q) end
  local t, s, lim = {}, 0, 5
  for i = 1, 30 do t[i] = Q_(i * 7 % 5, i % 4) end
  Q.__le = function (a, b) return a.q < lim end
  for i = 1, 600 do
    local a, b = t[i % 30 + 1], t[i * 11 % 30 + 1]
    if a < b then s = s + i end if a == b then s = s + 1 end
    if a <= b then s = s + 3 end
    if i % 100 == 0 then lim = lim - 1 end
    if P_(i % 3) < P_(1) then s = s + 7 end if P_(i % 3) == P_(1) then s = s + 11 end
  end
  print(s, lim, calls)
end
-- a number instead of the second table (the calls before need one level more)
do
  local eq = F[4]
  for i = 1, 30 do pcall(eq, P_(1), P_(4), 100) end
  print(pcall(eq, P_(1), 5, 100)) print(pcall(eq, P_(1), "x", 100))
end
