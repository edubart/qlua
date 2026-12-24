-- regions: an upvalue that found no register makes an instruction take
-- another route than the one its code was planned with, and a function
-- already checked, or a copy done late, is forgotten on the way to code
-- planned with it: that code is compiled without it (point t2.edge.fact).
-- It was refused for good; pinned below: nothing is refused for "state".
-- (how many exactly depends on the hash seed: without the point it is 150 or more)
-- decide: deopts 36;
local U1 = 0
local C = {}
C.__index = C
function C:n (x) return self.dflt or x end
local function F (a, b, c, d, n, o, A)
  local p, q, s, extra = -3, a, '', 0
  for i0, e in ipairs(A) do
    extra = extra + 1
    if i0 < (i0 + q) and p > 0 then end
    A[i0].g = o:n(c)
    d = d | U1; q = q * U1; b = b + U1; q = q * U1; U1 = p
    c = c << (U1 & 15); p = p << (a & 15); p = p - U1 * 2
  end
  return b, c, d, p, q, extra
end
local vals = {0, 1, -1, 2, 7, 0.5, -2.5, -0.0, 1/0, 0/0, 2^53, "3", "0.25", 10, 4.0, 3, 1.5}
local function mkobj (x) return setmetatable({f = x, g = x + 1}, C) end
for it = 1, 150 do
  U1 = 0
  local a, b, c, d = -3, 2, -1, 5
  if it > 66 and it % 2 == 0 then
    local h = it * 7 + 26
    a = vals[h % #vals + 1]
    if it % 3 == 0 then b, c = vals[(h * 3) % #vals + 1], vals[(h * 5) % #vals + 1] end
    if it % 5 == 0 then U1 = vals[(h * 11) % #vals + 1] end
  end
  local A = {}
  for i = 1, 7 do A[i] = mkobj(i) end
  print(it, pcall(F, a, b, c, d, it % 3 + 2, A[7], A))
end
