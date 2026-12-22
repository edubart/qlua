-- regions: SETUPVAL whose value is a pending copy of another upvalue
-- ('U2 = U1').  The write ends the copies of upvalues first; the copy may
-- get no register then (all are taken), and the value must come from the
-- slot ('lowsetupval' of ljit_r_tr.c), not from the register of before.
local F1, F2 = 1.5, 0.0
local I1, I2 = 3, 0

local function flt(n, a, b, c, d, e, g)
  local s = 0.0
  for i = 1, n do
    s = s * F1; s = s + a; s = s / F1; s = s + b; s = s - F1; s = s * c
    s = s / F1; s = s + d
    s = s * F1; s = s * e; s = s / F1; s = s / F1
    F2 = F1
    s = s * F2; s = s + a; s = s * b; s = s / c; s = s + d; s = s / e
  end
  return s
end

local function int(n, a, b, c)
  local s = 0
  for i = 1, n do
    s = s + I1; s = s ~ a; s = s * I1; s = s + b; s = s * I1; s = s + c
    s = s ~ I1; s = s + I1
    I2 = I1
    s = s + I2; s = s + a; s = s & b; s = s + c
  end
  return s
end

for r = 1, 4 do
  F1, F2 = 1.5 + r, 0.0
  I1, I2 = 3 + r, 0
  print(r, string.format("%.17g", flt(150, 1.25, 2.5, 0.75, 3.5, 1.125, 7.0)), F2)
  print(r, int(150, 21, 0xffff, 9), I2)
end
