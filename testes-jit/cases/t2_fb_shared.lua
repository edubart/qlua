-- tier 2: what a failed type guard teaches is shared by the regions of a
-- function.  'sum' has two, the loop and the whole function, both compiled
-- for integers; given floats, each fails the same guard once.  The second
-- failure says nothing new (its code is older than what the first one
-- taught): the slot is a float, not "sometimes one, sometimes the other",
-- which has no register (point t2.fb.shared).  Pinned below (decide.sh): the
-- integers of the last call fail the guards of both regions again, as they
-- are now compiled for floats.
-- decide: deopts 4;
local function sum(t, n)
  local s = 0
  for i = 1, n do
    s = s + t[i]
  end
  return s
end
local ints = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}
local flts = {1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5, 9.5, 10.5}
print(sum(ints, 10), sum(ints, 10), sum(ints, 10))
print(sum(flts, 10), sum(flts, 10), sum(flts, 10))
print(sum(flts, 10), sum(flts, 10), sum(ints, 10))
