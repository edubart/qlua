-- regions: a result whose type at the last pass is not the one the
-- register was chosen for.  An upvalue that got no register loses its known
-- type ('spill' of ljit_r_tr.c), so the type of an operand is guessed again
-- per instruction, and an instruction planned as integer computes a float
-- (or the reverse): it must not go to the register of the same number in
-- the other bank, which holds another live value ('setreg').  The upvalues
-- change type between calls, so that the versions disagree.
local U1, U2, U3, U4 = 1, 2, 3, 4
local function f(n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    x1 = x1 * x8
    for j = 1, 3 do end
    x2 = x8 - U1
    for j = 1, 3 do
      x1 = U2 + U3
      U1 = x2
      x2 = U4 - U3
      x3 = x8 + U3
    end
    x8 = U3 - (x6 * 2.5)
    x8 = U1 * U4
    x5 = 5 * (x3 + x6)
    x8 = x9 + 4.5
    x4 = 2 * (x1 + x3)
    x7 = 5 - U4
    for j = 1, 3 do x9 = 4 + x5 end
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local V = {1, 2, 3, 0.25, 2.5, -7, 0.5, 5}
local function str(...)
  local t = {...}
  for i = 1, #t do
    t[i] = math.type(t[i]) == "float" and string.format("%.17gf", t[i]) or
           tostring(t[i])
  end
  return table.concat(t, " ")
end
for r = 1, 16 do
  for k = 1, 4 do
    local h = r * 5 + k * 3
    U1, U2, U3, U4 = V[h % 8 + 1], V[h // 8 % 8 + 1], V[h % 5 + 1], V[k]
    print(r, k, str(f(k == 2 and 2000 or 60, V[h % 8 + 1])))
  end
end
