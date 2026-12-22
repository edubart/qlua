local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local Y, _, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.tfor", function() return runco(function()
  local s = 0
  for k, v in function(_, i) Y("iter"); if i < 3 then return i + 1, i end end, nil, 0 do s = s + k end
  return "DONE", s end) end)
