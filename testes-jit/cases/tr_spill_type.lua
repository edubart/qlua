-- regions: a result whose type at the last pass is not the one the
-- register was chosen for.  An upvalue that got no register loses its known
-- type ('spill' of ljit_r_tr.c), so the type of an operand is guessed again
-- per instruction, and an instruction planned as integer computes a float
-- (or the reverse): it must not go to the register of the same number in
-- the other bank, which holds another live value ('setreg').  The upvalues
-- change type between calls, so that the versions disagree.
local U1, U2, U3, U4 = 1, 2, 3, 4
local function f (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    for j = 1, 3 do end
    for j = 1, 3 do
      x8 = 2 - U2
      x4 = 2 * (U4 - U3)
      x7 = x8 + (x1 + 2)
      x1 = x5 * (U2 * 2)
    end
    U3 = U4 * U1
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function g (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    for j = 1, 3 do x5 = x7 * (x6 + 2.5) end
    x3 = 5 - U1
    U4 = x3 - (x8 - 4.5)
    for j = 1, 3 do
      x9 = x9 - U2
      U1 = 5 - U2
    end
    for j = 1, 3 do end
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local V = {1, 2, 3, 0.25, 2.5, -7, 0.5, 5}
for _, h in ipairs{f, g} do
  for r = 1, 16 do
    for k = 1, 4 do
      local s = r * 5 + k * 3
      U1, U2, U3, U4 = V[s % 8 + 1], V[s // 8 % 8 + 1], V[s % 5 + 1], V[k]
      print(r, k, table.concat({h(k == 2 and 200 or 60, V[s % 8 + 1])}, " "))
    end
  end
end
