-- tier 2: a region gets no more versions once they have T2_MAXCODE bytes of code (point
-- t2.ver.cap); then a check that fails goes to tier 1.  Here 45 parameters change their
-- types one by one.  Each such exit has to bring the program on: a region that begins in a
-- loop over 'ipairs' with one variable, at an item of another type than the first one's,
-- leaves that turn to tier 1.  (Mutant t2.val.iter1 leaves to the call that gets the item,
-- and begins with the same item again, for ever.)  Pinned: more than 2000 entries; without
-- the limit there are about 1200.
-- decide: entries 2
local N, p, b, v, t = 45, {}, {}, {}, {}
for k = 1, N do p[k] = "a" .. k; b[k] = ("s = s + aN * i; s = s - aN / 2; s = s + aN % i"):gsub("N", k); v[k] = k end
local f = load("local r = {1, 1.5}; return function (t, " .. table.concat(p, ", ") .. [[)
  local s = 0
  for i in ipairs(t) do
    r[1] = 1.5; r[1] = 1  -- (tags change: each turn checks its item)
    ]] .. table.concat(b, "; ") .. " end return s end")()
for i = 1, 20 do t[i] = i end
for k = 0, N do
  if k > 0 then v[k] = v[k] + 0.5 end
  for r = 1, 2 do f(t, table.unpack(v)) end
end
t[3] = 2.5
local sum = 0
for k = N, 1, -1 do  -- (one of these fits the last version)
  v[k] = k
  for r = 1, 2 do sum = sum + f(t, table.unpack(v)) end
end
print(sum)
