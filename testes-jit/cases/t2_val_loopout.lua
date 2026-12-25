-- A region that ends at a jump back from the middle of an inner loop: the ways out
-- of it go on at the end of that inner loop, whose index is no variable there.
local function f (c, d, m)
  local n, i = 0, 0
  while i < m do i = i + 1
    if i > 400 then d = 5 end
    for i1 = i, i + c do
      n = n + i1
      if n % d == 0 then goto done end
    end
    ::done::
  end
  return n
end
local function g (t, d, m)
  local n, i = 0, 0
  while i < m do i = i + 1
    for i1, x in ipairs(t) do
      n = n + x
      if n % d == 0 then goto done end
    end
    ::done::
  end
  return n
end
local t = {1, 2, 3, 4, 5, 6, 7, 8}
for it = 1, 40 do
  print(f(8, 5, 30), f(8, 1, 440), f(8, it, 30), f(it, 5, 30))
  print(g(t, 5, 30), g(t, 1, 30), g(t, it, 30), g(t, 1, 100))
end
