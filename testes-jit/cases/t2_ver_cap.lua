-- tier 2: at most T2_MAXVER versions of a region (point t2.ver.cap); then a
-- check that fails goes to tier 1.  Each of 24 parameters fails a check of
-- its own.
-- decide: compiled 27,
local N, p, b = 24, {}, {}
for k = 1, N do p[k] = "a" .. k; b[k] = "s = s + a" .. k .. " * i" end
local f = load("return function (n, " .. table.concat(p, ", ") .. [[)
  local s = 0
  for i = 1, n do ]] .. table.concat(b, "; ") .. " end return s end")()
local v = {}
for k = 1, N do v[k] = k end
for k = 0, N do
  if k > 0 then v[k] = v[k] + 0.5 end
  for r = 1, 2 do print(f(20, table.unpack(v))) end
end
