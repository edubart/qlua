-- Variables that are nil until a loop finds something: a number, a float, a table; read
-- on both ways of a test, given up again, and with a value of another type at the entry.
local function find(a, lim)
  local row, least
  for i = 1, #a do
    local v = a[i]
    if v > lim then
      if not row or v < least then row, least = i, v end
    end
  end
  return row, least
end
local function last(a, t)
  local best
  for i = 1, #a do
    if a[i] > 0.5 then best = t end
    if best then best.n = best.n + 1 end
    if best == nil then t.z = i end
  end
  return best
end
local function flip(n)
  local x, c = nil, 0
  for i = 1, n do
    if x then c = c + x; x = nil else x = i end
  end
  return x, c
end
local function wl(n)
  local x, c, i = nil, 0, 0
  while i < n do
    i = i + 1
    if i % 3 == 0 then x = nil elseif i % 3 == 1 then x = i * 0.5 end
    if x ~= nil then c = c + x end
    local y = x
    if not y then c = c + 1 end
  end
  return x, c, i
end
-- (its table lives until the first turn that needs it)
local function once(n, r, u)
  local s = 0
  for i = 1, n do
    if u and i % 3 == 1 then
      for h = 1, 3 do s = s + u[1] * h end
      u = nil
    else u = r end
  end
  return s, u
end
for k = 1, 30 do
  local a = {}
  for i = 1, 40 do a[i] = (i * 7919 * k % 101) / 101 end
  print(find(a, 0.3))
  print(find(a, 2))
  local t = {n = 0, z = 0}
  print(last(a, t) == t, t.n, t.z)
  print(flip(50 + k))
  print(wl(60 + k))
  print((once(30, {n = 5, 2.5}, k % 3 == 0 and {n = 9, 3} or nil)))
end

-- a number or nil at the entry of the loop, and then something else (t2.val.slotis)
local function first(a, x)
  local c = 0
  for i = 1, #a do
    if x then c = c + x; x = nil end
    if a[i] == 3 then x = i end
  end
  return c, x
end
local a = {1, 2, 4, 5, 6, 7, 8, 9}
for k = 1, 60 do first(a, k) end
for k = 1, 60 do first(a, k % 2 == 0 and k or nil) end
print(first(a, 7))
print(first(a, nil))
print(first(a, 0.5))
print(first(a, "10"))
print(first(a, false))
print(first(a, setmetatable({}, {__add = function(c) return c + 100 end})))

-- sums and differences of items that are integers or floats, up to 2^53 and beyond:
-- those of integers are exact (t2.val.fitadd)
local function add(r, p)
  for j = 1, #r do r[j] = r[j] + p[j] end
  for j = 1, #r do p[j] = r[j] - p[j] end
end
local function mix(k) return {k, 0.5, k + 1, 2.25, 3, k + 2, 1.5, -k} end
for k = 1, 40 do
  local r, p = mix(k), mix(3 * k)
  add(r, p)
  print(table.concat(r, " "), table.concat(p, " "))
end
for _, k in ipairs{(1 << 53) - 4, (1 << 52) + 1, 1 << 53, math.maxinteger - 5} do
  local r, p = mix(k), {3, 2, k - 1, 0.25, k, 5, k, -7}
  add(r, p)
  print(table.concat(r, " "), table.concat(p, " "))
end
