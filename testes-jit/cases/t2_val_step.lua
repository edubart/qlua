-- The value of the counter for the next turn, where the move to the slot's register
-- has to wait for the step: the register also holds a value that the way out needs.
local function f (b, c, n)
  local a = 0
  for i = 1, n do
    a = b + c
    b = i
    c = a & 7
  end
  return a, b, c
end
local function g (b, c, n)  -- (more numbers than registers)
  local a, d, e, h, k, m, o = 0, 1, 2, 3, 4, 5, 6
  for i = n, 1, -3 do
    a = b + c
    d = d + e; e = e ~ h; h = h + k; k = k ~ m; m = m + o; o = o ~ d
    b = i
    c = a & 7
  end
  return a, b, c, d, e, h, k, m, o
end
for t = 1, 6 do
  print(f(47, 41, 12)); print(f(1, 2, 0)); print(f(1, 2, 1)); print(f(47, 41, 100 + t))
  print(g(47, 41, 12)); print(g(47, 41, 100 + t))
end
