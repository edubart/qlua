-- items kept from one turn of a loop to the next ('carry' in ljit_r_tr.c):
-- t[i-1] is the number that the turn before stored in t[i]; not when another
-- store was in between, by any name of the table, or with another step.

local function show (t, n)
  local r = {}
  for i = 1, n do r[i] = (math.type(t[i]) or "-") .. " " .. tostring(t[i]) end
  return table.concat(r, " ")
end
local function new (n, f) local t = {} for i = 1, n do t[i] = f(i) end return t end
local function half (i) return i * 0.5 end
local function int (i) return i end
local N = 24

local function sum (a, t, lo, n, s)              -- the plain one, any step
  for i = lo, n, s do a[i] = a[i-1] * 0.5 + t[i] end
end
local function sum1 (a, t, n)
  for i = 2, n do a[i] = a[i-1] + t[i] end
end
local function down (a, t, n)
  for i = n, 2, -1 do a[i-1] = t[i] a[i] = a[i+1] + t[i] end
end
local function down1 (a, t, n)
  for i = n - 1, 1, -1 do a[i] = t[i] - a[i+1] * 0.5 end
end
local function up (a, t, n)                      -- the item is not written yet
  for i = 2, n - 1 do a[i] = a[i+1] + t[i] end
end
local function alias (a, b, t, n)                -- b may be a
  for i = 3, n do a[i] = a[i-1] + t[i]; b[i] = t[i] * 2 end
end
local function alias2 (a, b, t, n)               -- ... by another key
  for i = 3, n - 1 do a[i] = a[i-1] + t[i]; b[i+1] = t[i]; b[i-2] = 0.25 end
end
local function const (a, b, t, n)
  for i = 3, n do a[i] = a[i-1] + t[i]; b[7] = t[i] end
end
local function cond (a, t, n)                    -- some turns do not store
  for i = 2, n do if i % 3 ~= 0 then a[i] = a[i-1] + t[i] end end
end
local function cond2 (a, t, n)                   -- some do not load
  local s = 0.0
  for i = 2, n do
    if i % 3 ~= 0 then s = s + a[i-1] end
    a[i] = s + t[i]
  end
  return s
end
local function cond3 (a, t, n)                   -- past both, past one
  for i = 2, n do
    local s = t[i]
    if i % 4 == 0 then goto next end
    if i % 5 ~= 0 then s = s + a[i-1] end
    if i % 3 ~= 0 then a[i] = s end
    ::next::
  end
end
local function other (a, b, t, n)                -- the slot gets another table
  for i = 2, n do
    a[i] = a[i-1] + t[i]
    if i % 7 == 0 then a, b = b, a end
  end
end
local function key (a, t, n)                     -- the key from two ways
  for i = 3, n do a[i] = a[i % 4 == 0 and 1 or i-1] + t[i] end
end
local function key2 (a, t, n)                    -- another step inside
  for i = 3, n do local j = i j = j - 1 a[i] = a[j] + a[i-2] + t[i] end
end
local function kind (a, t, n)                    -- now an integer, now a float
  for i = 2, n do a[i] = (i % 5 == 0 and t[i] or i) a[i] = a[i-1] + a[i] end
end
local function hole (a, t, n)
  for i = 2, n do local v = a[i-1]; a[i] = i % 6 ~= 0 and t[i] or nil
    if v then a[1] = v end end
end
local function row (r, n, s)                     -- of a table of distances
  local left = 0
  for i = 2, n do
    local d = math.min(r[i] + 1, r[i-1] + 1, left + ((i * s) & 1))
    left = r[i]; r[i] = d
  end
end
local function dist (cur, a, b)                  -- library calls in the loop
  for j = 2, #b do
    local c = a:byte(1) == b:byte(j) and 0 or #b:sub(j, j + 1)
    cur[j] = math.min(cur[j] + 1, cur[j-1] + 1, c * 3)
  end
end
local function callee (a, i, x) a[i] = x end
local function inl (a, t, n)                     -- stored by an inlined function
  for i = 2, n do a[i] = a[i-1] + t[i]; callee(a, i, t[i]) end
end
local function get (x) return x * 0.5 end
local function inl2 (a, t, n)
  for i = 2, n do a[i] = get(a[i-1]) + get(t[i]) end
end
local function nest (m, n)
  for y = 2, n do
    local v, p = m[y], m[y-1]
    for x = 2, n - 1 do v[x] = 0.25 * ((v[x-1] + v[x+1]) + p[x]) + 0.5 * v[x] end
  end
end

for _, f in ipairs{half, int, function (i) return i % 4 == 0 and i or i + 0.5 end} do
  local t = new(N + 2, f)
  for r = 1, 12 do
    local z = r > 8 and 1 or 0.5
    local function go (name, g, ...)
      local a = new(N + 2, function (i) return z * i end)
      g(a, ...)
      if r % 4 == 0 then print(name, show(a, N + 2)) end
    end
    go("sum", sum, t, 2, N, 1)
    go("sum2", sum, t, 2, N, r > 6 and 2 or 1)
    go("sum-1", sum, t, r > 6 and N or 2, r > 6 and 2 or N, r > 6 and -1 or 1)
    go("sum1", sum1, t, N)
    go("down", down, t, N); go("down1", down1, t, N); go("up", up, t, N)
    go("cond", cond, t, N); go("cond2", cond2, t, N); go("cond3", cond3, t, N)
    go("key", key, t, N); go("key2", key2, t, N); go("kind", kind, t, N)
    go("inl", inl, t, N); go("inl2", inl2, t, N)
    for k, g in ipairs{alias, alias2, const, other} do
      go("a" .. k, function (a) local b = new(N + 2, half)
        g(a, b, t, N); g(a, a, t, N); a[1] = b[N] end)
    end
    if f ~= int or r > 1 then go("hole", hole, t, N) end
    local w = new(N, int); row(w, N, r); row(w, N, 1)
    if r % 4 == 0 then print("row", show(w, N)) end
    dist(w, "a", ("abcab"):rep(4)); dist(w, "b", ("abcab"):rep(4))
    if r % 4 == 0 then print("dist", show(w, N)) end
  end
end
local m = {}
for y = 1, N do m[y] = new(N, function (x) return x * y % 7 + 0.5 end) end
for _ = 1, 9 do nest(m, N) end
print(show(m[N], N))

-- a hook that writes the item
local a, t = new(400, half), new(400, half)
local n = 0
for r = 1, 6 do
  debug.sethook(r > 3 and function () n = n + 1 for i = 1, 400 do a[i] = -1.5 end end or nil, "", 50000)
  for _ = 1, 40 do sum1(a, t, 400) end
end
debug.sethook()
print(n > 0)
for i = 1, 400 do a[i] = 0.5 end
sum1(a, t, 400) print(a[400])
-- metamethods
local log = 0
local p = setmetatable({}, {__index = function (_, i) return i * 0.5 end,
                            __newindex = function () log = log + 1 end})
for _ = 1, 10 do sum1(p, t, N) end
print(log, next(p))
