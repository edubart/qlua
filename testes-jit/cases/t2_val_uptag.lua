-- t2.val.uptag: the tags of outer variables are kept apart from those of tables: a table that gets
-- new keys or other types does not touch them, and what a loop stores in a variable
-- itself is seen, also by another function with the same variable.
local x, y, n = 1, 2.5, 0
local function set (t, v)
  local s = 0
  for i = 1, 20 do
    t[i % 7] = (i % 3 == 0) and "a" or i  -- (tags of items change)
    t["k" .. i] = i
    if x then s = s + (i % 2 == 0 and y or 1) end
    n = n + 1
    if i == v then x = i + 0.5 end
    if i == v + 1 then s = s + x * 2; x = i end
    if i == v + 2 then s = s + (x // 1); x = v < 5 and nil; end
  end
  return s
end
for r = 1, 30 do
  x, y = r % 2 == 0 and r or r + 0.25, r % 5 == 0 and r or 2.5
  local s = set({}, r % 25)
  if r % 6 == 0 then print(r, s, x, y, n, math.type(x), math.type(n)) end
end
local function other () return x end
local function kinds (n)
  local s = 0
  for i = 1, n do
    x = i
    s = s + other()
    x = i + 0.5
    s = s + other()
    x = (i % 4 == 0) and i or i / 2
    s = s + other() + x
  end
  return s
end
for r = 1, 20 do x = r; y = kinds(12) end
print(y, x)
local function make ()
  local z = 1.5
  return function (n)  -- z is a float where it is read, but once
    local s = 0.0
    for i = 1, n do
      s = s + z
      if i % 3 == 0 then z = i end
      s = s + z * 2
      z = i + 0.5
    end
    return s
  end, function () return z end
end
local change, get = make()
for r = 1, 20 do y = change(9) end
print(y, get())
