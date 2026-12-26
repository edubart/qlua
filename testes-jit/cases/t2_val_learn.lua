-- What failed checks teach the value compiler (ljit_v_learn.c, 'vexpect'): arrays with
-- integers and floats, items that were nil, arrays that grow or begin at 0
-- by way of C, so that no caller compiles them into its own loop
local function c (f, ...) return coroutine.wrap(f)(...) end
local function show (x) return math.type(x) == "float" and ("%.17g"):format(x) .. "f" or tostring(x) end
local function p (...) local t = table.pack(...); for i = 1, t.n do t[i] = show(t[i]) end print(table.concat(t, " ")) end

-- numbers of either type: read, stored, multiplied
local function sum (a, n) local s = 0.0 for i = 1, n do s = s + a[i] * 0.5 end return s end
local function inc (a, n) for i = 1, n do a[i] = a[i] + 1 end end
local function mul (a, b, n) local s = 0 for i = 1, n do a[i] = a[i] * b[i]; s = s + 1 / (a[i] + 0.0) end return s end
local a, b = {}, {}
for i = 1, 20 do a[i] = i % 3 == 0 and i or i + 0.5; b[i] = i % 2 == 0 and 2 or 0.5 end
for r = 1, 20 do p(c(sum, a, 20)); c(inc, a, 20) end
p(table.unpack(a))
for r = 1, 9 do c(mul, a, b, 20) end
p(table.unpack(a))
for i = 1, 20 do a[i] = i % 2 == 0 and 0 or -0.0; b[i] = i % 4 == 0 and -5 or -2.5 end
p(c(mul, a, b, 20)); p(table.unpack(a))         -- (0 * -5 is 0, not -0.0)
local function half (a, b, r, n) for i = 1, n do local x = a[i] * b[i]; r[i] = x * 0.5; b[i] = x end end
for i = 1, 20 do a[i] = i % 2 == 0 and 0 or 0.0; b[i] = i % 4 < 2 and -5 or -2.5 end
local h = {}; for i = 1, 20 do h[i] = 0.5 end
for r = 1, 6 do c(half, a, b, h, 20); p(table.unpack(h)); p(table.unpack(b)) ; b[r] = -3 end
for i = 1, 20 do a[i] = i % 3 == 0 and (1 << 52) + 1 or i % 3 + 0.5 end
for r = 1, 3 do for i = 1, 20 do b[i] = i % 2 == 0 and 3 or 0.5 end c(half, a, b, h, 20); p(table.unpack(b)) end
local function copy (a, b, n) for i = 1, n do b[i] = a[i] end end
for r = 1, 4 do a[r] = r % 2 + 1; c(copy, a, b, 20) end
a[7] = (1 << 53) + 1                          -- no float is the same
c(copy, a, b, 20); p(b[7]); a[7] = "x"; c(copy, a, b, 20); p(b[7]); a[7] = (1 << 53) + 1
for r = 1, 4 do c(inc, a, 20) p(a[7], c(sum, a, 20)) end

-- a variable of either type
local function var (x, n) local s = x for i = 1, n do s = s + i * x end return s end
for r = 1, 12 do p(c(var, r % 2 == 0 and r or r * 0.5, 9)) end
p(c(var, (1 << 53) + 1, 9)); p(c(var, "3", 9)); p(pcall(var, {}, 9))

-- filled from 1, 0 or behind the last item on
local function fill (n, m) local t = {} for i = 1, n do t[i] = i * m end return t end
local function fill0 (t, n, x) for i = 0, n do t[i] = x end return t end
local function sum0 (t, n) local s = 0 for i = 0, n do s = s + t[i] end return s end
local function add (t, n, x) for i = 1, n do t[#t + 1] = x end return t end
for r = 1, 20 do
  local t, u = c(fill, r, 3), c(fill0, {}, r, 0.5)
  p(#t, t[r], #u, u[0], u[r], c(sum0, u, r))
  p(#c(add, t, r, r % 2 == 0 and "x" or t), type(t[r + 1]))
end
-- what was there is no number: seen
local t = c(fill0, {}, 9, 1); t[5] = "4"; p(c(sum0, t, 9)); p(pcall(sum0, {[0] = 1, 2, {}}, 2))
for r = 1, 5 do t = c(fill0, {}, 9, 1); t[5] = {}; c(fill0, t, 9, 2); p(c(sum0, t, 9)) end
-- metatables: '__index', '__newindex'
local log = 0
local mt = {__newindex = function (t, k, v) log = log + 1; rawset(t, k, v + 1) end, __index = function (t, k) return 100 end}
for r = 1, 5 do
  t = setmetatable({3, 4}, mt); c(fill0, t, 4, r); p(log, t[0], t[1], t[2], t[3], t[4])
  t = setmetatable({3, 4}, mt); p(c(sum0, t, 3))
end
-- nil from '__index'
local function nils (t, n) local s = 0 for i = 1, n do if t[i] == nil then s = s + i end end return s end
for r = 1, 5 do p(c(nils, {}, 9)) end p(c(nils, setmetatable({}, mt), 9))
-- a number takes the place of a table that was read before
local function over (t, u, n)
  local s = 0
  for i = 1, n do local q = u[i]; s = s + q[1]; t[i] = 2; q = u[i]; s = s + q[1] end
  return s
end
local function rows (n) local t = {} for i = 1, n do t[i] = {i} end return t end
for r = 1, 5 do p(c(over, {}, rows(9), 9)) end
t = rows(9); p(pcall(c, over, t, t, 9))
-- an old table that gets new objects: the collector must see them
local old = rows(40)
local function objs (t, u, n) for i = 1, n do t[i] = u[i] end end
c(objs, {}, rows(9), 9); c(objs, {}, rows(9), 9); c(objs, old, rows(40), 40)
for _, mode in ipairs{"generational", "incremental"} do
  collectgarbage(mode); collectgarbage()
  for r = 1, 60 do
    if mode == "incremental" then collectgarbage("step", 1) end
    c(objs, old, rows(40), 40); c(rows, 99); collectgarbage("step", 1); c(rows, 99)
    local s = 0 for i = 1, 40 do s = s + old[i][1] end
    if r % 20 == 0 then p(s) end
  end
end
-- more items are there at the end of the loop than at its start
local function more (t, u, m) local s = 0 for i, v in ipairs(t) do s = s + i; if i < m then u[i + 3] = v end end return s, #t end
for r = 1, 6 do p(c(more, rows(3), rows(3), r)) end
for r = 1, 6 do t = rows(3); p(c(more, t, t, r)) end
-- the items of the loop change their type
local function chg (t, u, x) local s = 0 for i, v in ipairs(t) do s = s + v; if i < 4 then u[i + 1] = x end end return s end
for r = 1, 12 do t = {1, 2, 3, 4}; p(c(chg, t, r > 6 and t or {1, 2, 3, 4}, r % 2 == 0 and 2.5 or 7)) end

-- integers that no float is the same as: rounded where a float is asked for, else not
local B = (1 << 53) + 1
local function half2 (a, n) local s = 0.0 for i = 1, n do s = s + a[i] * 0.5 end return s end
local function less (a, n, x) local c = 0 for i = 1, n do if a[i] <= x then c = c + 1 end end return c end
local function last (a, n, x) local m = 0.5 for i = 1, n do if a[i] ~= 7 then m = a[i] end end return m == x end
for r = 1, 12 do
  local a = {}; for i = 1, 20 do a[i] = (i + r) % 3 == 0 and i or i + 0.5 end
  if r > 8 then a[20] = B; a[9] = B - 2 end
  p(c(half2, a, 20), c(less, a, 20, 2.0^53), c(last, a, 20, 2.0^53), c(last, a, 20, B))
end
