-- regions: a loop compiled again without a fact that one of its edges does
-- not have (see t2_edge_fact): the function in the upvalue 'L1' is not
-- known any more, but the late copies of 'L1' still need that it is no slot
-- of the running frame.  Caught by the check of regions (ljit_r_trck.h: the
-- builds ltests and check); the results are right either way.
local AV = {1, 2, 3, 4.5, 5, 6, 7, 8}
local L1 = function (v, x) return x end
local function F (a, b, c, p, N)
  for i = N + 0.5, 1, -1 do
    if (b * c) == (b + 0.0) then b = ((p - L1(AV, i)) / 0.0) end
  end
  return b
end
for it = 1, 40 do
  print(pcall(F, 7, 7, math.maxinteger - 1, 0.5, it % 9 + 1))
end
for it = 1, 40 do print(pcall(F, 7, 7, it % 3 == 0 and 1 or 2, 0.5, it % 9 + 1)) end
