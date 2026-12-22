-- regions: an upvalue that found no register makes an instruction take
-- another route than the one its code was planned with, and a function
-- already checked, or a copy done late, is forgotten on the way to code
-- planned with it: that code is compiled without it (point t2.edge.fact).
-- It was refused for good; pinned below: nothing is refused for "state".
-- decide: inlined: compiled 6,
local U1, U2 = 1, 3
L2 = function (x) return x * 2 end  -- (a global)
local function F (d, n, A)
  local p, q = 5, d
  local i = 0
  while i < n do
    i = i + 1
    p = L2(p, q, i)
    p = (d + U2) + A[1].f
  end
  return p
end
local C = {}
C.__index = C
function C:n (x)
  local s = 0
  for q = 1, 2 do s = s + self.f end
  return s
end
local function G (q, o, A)
  for i = 3, 1, -0.5 do
    q = ((o:n(q) - A[2].f) / 1e10) * (U1 ^ 2.0)
  end
  return q
end
local A = {}
for i = 1, 7 do A[i] = {f = i * 0.5, g = i} end
for it = 1, 150 do
  local o = setmetatable({f = it, g = 1}, C)
  print(it, F(3, it % 3 + 2, A), G(1e10, o, A))
end
