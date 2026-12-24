-- Numbers that are integers at times and floats at others: the loop parts where
-- one is loaded or first used, into a way for each, until it is dead.
collectgarbage("incremental")
local out = {}
local function P (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  out[#out + 1] = table.concat(t, " ")
end
local function mixed (n, k)
  local t = {}
  for i = 1, n do t[i] = i % k == 0 and i * 0.5 or i end
  return t
end
local F = {}

function F.items (t, n)  -- of both kinds, added and compared
  local s, m = 0, 0
  for i = 1, n do local x = t[i]; s = s + x; if x > m then m = x end end
  return s, m
end
function F.least (t, n)  -- the least of sums, stored again
  local c = 0
  for i = 2, n - 1 do
    local a = t[i - 1] + t[i + 1]
    if a < t[i] then t[i] = a; c = c + 1 end
  end
  return c, t[2], t[n - 1]
end
function F.fields (t, n)
  local o, s = {v = 1, w = 2.5}, 0.5
  for i = 1, n do
    s = s * 0.5 + o.v * o.w - o.v
    if i % 3 == 0 then o.v = i elseif i % 3 == 1 then o.v = i * 0.25 end
    if i % 5 == 0 then o.w = t[i] end
  end
  return s, o.v, o.w
end
function F.copies (t, n)  -- one value in several slots, and swapped
  local a, b, s = 1, 2.5, 0
  for i = 1, n do
    local x = t[i]
    local y = x
    a, b = b, a
    s = (s + y * a - x) % 1000
    if y ~= x or -y ~= -x then s = s + 1 end
  end
  return s, a, b
end
function F.many (t, n)  -- more ways than there may be
  local s = 0
  for i = 6, n do
    local a, b, c, d = t[i], t[i - 1], t[i - 2], t[i - 3]
    local e, f = t[i - 4], t[i - 5]
    if a < b then s = s + a end
    if c < d then s = s + d end
    if e < f then s = s - e end
    s = (s + a * b - c * d + e * f) % 77
  end
  return s
end
function F.chain (t, n)  -- the value of the last turn, of one kind or the other
  local x, s = 0, 0
  for i = 1, n do
    if t[i] > x then x = t[i] else x = x - 3 end
    if x == 7 or x <= 2 then s = s + 1 end
  end
  return x, s
end
function F.rows (t, n)  -- tables in slots
  local m = {t, {}, mixed(n, 3), mixed(n, 5)}
  local s = 0
  for k = 3, 4 do
    for i = 1, n do
      local x = m[1][i] + m[k][i]
      if x < m[k][i] * 2 then s = s + x; m[2][i] = x end
    end
  end
  return s, #m[2] > 0, m[2][n]
end
function F.keys (t, n)  -- as keys of tables
  local u, s = {}, 0
  for i = 1, 8 do u[i] = i end
  for i = 1, n do local k = t[i % 8 + 1]; s = s + (u[k] or 0.5); u[(k // 1) % 8 + 1] = k end
  return s
end
function F.called (t, n)  -- results of functions, asked where they are used
  local s = 0
  for i = 1, n do local x = rawget(t, i); s = (s + x * 2) % 1000; s = s - x end
  return s
end

local big = math.maxinteger
local function run (name, t, n)
  local r = table.pack(pcall(F[name], t, n))
  P(name, table.unpack(r, 1, r.n))
end
for _, name in ipairs {"items", "least", "fields", "copies", "many", "chain", "rows", "keys", "called"} do
  for k = 2, 5 do run(name, mixed(300, k), 300) end
  local g = {}
  for i = 1, 300 do g[i] = i % 9 == 0 and i or i + 0.5 end  -- mostly floats
  run(name, g, 300); g[299] = true; run(name, g, 300)
  local t = mixed(300, 3)  -- values that are no numbers, or not in the array
  t[200] = "17"; run(name, t, 300)
  t = mixed(300, 3); t[250] = nil; run(name, t, 300)
  t = mixed(300, 3); t[150] = 0 / 0; t[151] = -0.0; t[152] = big; t[153] = big + 0.0; run(name, t, 300)
  t = {}; for i = 300, 1, -1 do t[i] = i % 3 == 0 and i * 0.5 or i end; run(name, t, 300)
  t = setmetatable(mixed(100, 3), {__index = function (_, i) return i % 2 == 0 and i or i + 0.5 end})
  run(name, t, 300)
end
print(table.concat(out, "\n"))
