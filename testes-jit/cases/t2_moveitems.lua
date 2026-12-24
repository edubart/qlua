-- Numbers moved between arrays stay in registers; then other values come.
local function rev (p, i, j)
  while i < j do
    p[i], p[j] = p[j], p[i]
    i = i + 1; j = j - 1
  end
end
local function copy (t, u, n)
  for i = 1, n do u[i] = t[i]; u[n + i] = t[n + 1 - i] end
  return u
end
local function show (what, ...)
  print(what, pcall(function (t) rev(t, 1, #t); return table.concat(copy(t, {}, #t), " ") end, ...))
end
local ints, flts = {}, {}
for i = 1, 20 do ints[i] = i; flts[i] = i + 0.5 end
for _ = 1, 200 do rev(ints, 1, 20); rev(flts, 1, 20); copy(ints, {}, 20) end
show("integers", ints); show("floats", flts)
flts[7] = 7; show("one integer", flts)
ints[3] = "x"; show("a string", ints)
for _ = 1, 200 do rev(ints, 1, 20) end
show("again", ints)
ints[12] = nil
rev(ints, 1, 20); for i = 1, 20 do io.write(tostring(ints[i]), " ") end print()
local ro = setmetatable({}, {__index = function (_, i) return i * 2 end,
                             __newindex = function (t, i, v) rawset(t, i, v .. "!") end})
rev(ro, 1, 8); for i = 1, 9 do io.write(tostring(rawget(ro, i)), " ") end print()
