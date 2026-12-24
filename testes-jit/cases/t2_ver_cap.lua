-- tier 2: a region gets no more versions once they have T2_MAXCODE bytes of
-- code (point t2.ver.cap); then a check that fails goes to tier 1.  Each of
<<<<<<< HEAD
-- 96 parameters fails a check of its own.  (Pinned: 40 to 49 regions, as
-- the size of the code depends on the build; without the limit it is 121.)
-- decide: , compiled 4
local N, p, b = 96, {}, {}
for k = 1, N do p[k] = "a" .. k; b[k] = "s = s + a" .. k .. " * i + 1" end
=======
-- 168 parameters fails a check of its own.  (Pinned: 50 to 59 regions, as
-- the size of the code depends on the build; without the limit it is over 160.)
-- decide: , compiled 5
local N, p, b = 168, {}, {}
for k = 1, N do p[k] = "a" .. k; b[k] = "s = s + a" .. k .. " * i" end
>>>>>>> origin/jit-next
local f = load("return function (n, " .. table.concat(p, ", ") .. [[)
  local s = 0
  for i = 1, n do ]] .. table.concat(b, "; ") .. " end return s end")()
local v = {}
for k = 1, N do v[k] = k end
for k = 0, N do
  if k > 0 then v[k] = v[k] + 0.5 end
  for r = 1, 2 do print(f(20, table.unpack(v))) end
end
