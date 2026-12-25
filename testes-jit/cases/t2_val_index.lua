local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- the index of a turn is kept for the next one, in a register that has another
-- value until the loop's end (t2.val.index)
case("t2.val.index", function (it)
  local n, p, q, x = 7 + it % 3, 0, 0, 1
  for i = 1, n do q = p * i; x = x + x; p = i end
  local a, b, c = 0, 0, 0
  for i = n, 1, -2 do b = a * i; c = c + i; a = i end
  return p, q, x, a, b, c
end)
