-- tier 2: a type checked at the entry of a loop although only a rare path
-- needs it: when the check fails, the next region leaves it to that path
-- (point t2.fb.nohoist; pinned below, decide.sh).  Otherwise each new region
-- would fail in the same way, until there is none.  Here 'last' is an
-- integer wherever the loop sets it, and nil before.
-- decide: deopts 2;
local function f(n)
  local s = 0
  local last
  for i = 1, n do
    if i % 10 == 0 then s = s + last * 3 + last end
    s = s + i * 2
    if i % 10 == 9 then last = i end
  end
  return s
end
for r = 1, 12 do print(f(40 + r)) end
