-- regions: an upvalue that found no register makes an instruction take
-- another route than the one its code was planned with, and a function
-- already checked, or a copy done late, is forgotten on the way to code
-- planned with it: that code is compiled without it (point t2.edge.fact).
-- It was refused for good; pinned below: nothing is refused for "state".
-- decide: compiled 1, rejected 2 (last: too little in registers)
local AV = {1, 2, 3, 4, 5, 6, 7, 8}
local U1, U3 = nil, nil
local L1 = function(x, y) return (- (- x)) end
local function F2(a, b, c, t, N)
  local p, n = (1/0), 0
  for i = 1, 8, 1 do
    b = ((b + p) - ((a - i) + ((p * i) * ((a * i) / (a + i))))); p = L1(AV[i], AV[i])
    if not p then a = L1(AV[i], AV[i]) else if i ~= U1 then goto cont end end
    p = (b - (U3 * p))
    ::cont::
  end
  return a, b
end
for it = 1, 40 do print(pcall(F2, 0.0, 7, 2^53, nil, it)) end
