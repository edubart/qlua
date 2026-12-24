-- loops that read and write items by their index plus or minus values that the
-- loop does not change ('byindex', ljit_r_tr.c): checked at once, as a[i] is
local N <const> = 12
local function new (n, f)
  local t = {}
  for i = 1, n do t[i] = f and f(i) or i + 0.25 end
  return t
end
local function show (t)
  local s = 0.0
  for i = 1, #t do s = (s * 3 + t[i]) % 1000003.0 end
  return string.format("%.14g %d", s, #t)
end
local function call (f, ...) local v = f(...) return v end  -- (from Lua)
local function go (name, f, ...)  -- the last runs: what the first did not see
  local last, n
  for r = 1, 300 do
    local ok, v = pcall(call, f, r > 200, ...)
    v = tostring(ok) .. " " .. (type(v) == "number" and string.format("%.14g", v) or tostring(v))
    if v ~= last then
      if n then print(name, n, last) end
      last, n = v, 0
    end
    n = n + 1
  end
  print(name, n, last)
end

-- the constant, on both sides; items that are none
go("around", function (late)
  local t, s = new(N), 0.0
  if late then t[1] = 7 end
  for i = 2, N - 1 do s = s + t[i - 1] * 2 + t[i + 1] end
  return s
end)
go("last one", function (late)
  local t, s = new(N), 0.0
  if late then t[N] = "3" end
  for i = 2, N - 1 do s = s + t[i - 1] * 2 + t[i + 1] end
  return s
end)
go("past the end", function (late)
  local t, s = new(N), 0.0
  for i = 1, late and N or N - 1 do s = s + t[i + 1] end
  return s
end)
-- a row of a matrix: added, subtracted, more than one
local function rows (late, sub)
  local t, u, s = new(N * N), new(N * N), 0.0
  for y = 1, N - 1 do
    local off = y * N
    if late and y == 5 then t[off + 3] = 2; u[off - N + 4] = 1 end
    for x = 1, N do
      t[off + x] = t[off + x] * 0.5 + u[x + off] - u[x + off - N]
      if sub then s = s + t[x - sub + off] end
    end
  end
  return show(t) .. " " .. s
end
go("rows", rows)
go("rows, minus", rows, 2)
go("rows, minus a negative", rows, -1)
go("two rows", function (late)
  local t, s = new(4 * N), 0.0
  for y = 0, 2 do
    local p, q = y * N, (late and y or y + 1) * N
    for x = 1, N do s = s * 0.5 + t[p + x] - t[q + x] end
  end
  return s
end)
-- what is added changes in the loop
go("moving", function (late)
  local t, s, d = new(3 * N), 0.0, 1
  for x = 1, N do
    s = s * 0.5 + t[x + d]
    if late then d = d + 1 end
  end
  return s
end)
go("moving out", function (late)
  local t, s, d = new(3 * N), 0.0, 1
  for x = 1, N do
    s = s * 0.5 + t[x + d]
    if late and x > 4 then d = d + 9 end
  end
  return s
end)
-- a slot that keeps the sum of the turn before
go("old sum", function (late)
  local t, s, j, d = new(N + 3), 0.0, 1, 2
  for x = 1, N do
    s = s * 0.5 + t[j]
    if not late or x < 5 then j = x + d end
    s = s + t[j] * 0.25
  end
  return s
end)
go("old sum, next turn", function (late)
  local t, s, j, d = new(N + 3), 0.0, 1, 2
  for x = 1, N do
    s = s * 0.5 + t[j]
    j = x + d
  end
  return s + (late and t[j] or 0)
end)
go("sum of another loop", function (late)
  local t, s, j, d = new(N + 3), 0.0, 3, 2
  if late then t[N] = "7" end
  for x = 1, N - 2 do j = x + d end
  for x = 1, 6 do s = s * 0.5 + t[x + d] + t[j] end
  return s
end)
go("plus and minus", function (late)
  local t, s, d = new(4 * N), 0.0, N
  if late then t[3] = "7" end
  for x = N + 1, 2 * N do s = s * 0.5 + t[x + d] - t[x - d] end
  return s
end)
-- it is in a table that another one replaces
local function other (late, rows, more, p)
  local t, s = new(3 * N), 0.0
  local q = rows[1]
  if late then t[N + 9] = 4 end
  for x = 1, N do
    local j = x + rows[1].off
    s = s * 0.5 + t[j]
    if x == 6 then more[1] = p end
    s = s + t[x + rows[1].off] + t[j]
  end
  rows[1] = q
  return s
end
local rows1, far = {{off = 1}}, {off = 10}
go("another table", other, rows1, {1}, far)
go("another table, same place", other, rows1, rows1, far)
-- it is a field, which a store changes
local function field (late, o, p)
  local t, s = new(3 * N), 0.0
  o.off, p.off = 1, 1
  for x = 1, N do
    s = s * 0.5 + t[x + o.off] - t[o.off + x + 1]
    if late and x == 6 then p.off = N * 2 - 3 end
  end
  return s
end
local o = {off = 1}
go("field", field, o, {off = 1})
go("field, same table", field, o, o)
-- an item of another type is stored, by another name
local function alias (late, v)
  local t, s, d = new(3 * N), 0.0, 3
  local u = t
  for x = 1, N do
    s = s * 0.5 + t[x + d]
    if late and x == 4 then u[x + d + 2] = v end
  end
  return s
end
go("alias, float", alias, 0.5)
go("alias, integer", alias, 5)
go("alias, string", alias, "5")
go("alias, nil", alias)
-- sums that wrap around
go("wraps", function (late)
  local t, s, d = new(3 * N), 0.0, math.mininteger
  local e = late and math.mininteger or math.mininteger + 1
  for x = 1, N do s = s * 0.5 + t[x + d + e] end
  return s
end)
-- inlined functions; short loops; other steps
local W <const> = 5
local function at (x, y) return (y - 1) * W + x end
go("inlined", function (late)
  local t, s = new(W * W), 0.0
  if late then t[at(3, 3)] = 1 end
  for y = 2, W - 1 do
    for x = 2, W - 1 do
      local i = at(x, y)
      s = s * 0.5 + t[i - 1] + t[i + 1] + t[i - W] + t[i + W] - 4 * t[i]
    end
  end
  return s
end)
go("three turns", function (late)
  local t, s = new(N), 0.0
  for y = 2, late and N or N - 1 do
    for d = -1, 1 do s = s * 0.5 + t[y + d] end
  end
  return s
end)
go("steps", function (late)
  local t, s, d = new(3 * N), 0.0, 2
  for x = 1, N, late and 2 or 1 do s = s * 0.5 + t[x + d] end
  for x = N, 1, -1 do s = s * 0.5 + t[x + d] end
  return s
end)
