local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local Y, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.pcall", function() return runco(function()
  local ok, v = pcall(function() local o = O(); return o + 1 end)
  local ok2, e = pcall(function() Y("p2"); error("boom") end)
  return "DONE", ok, v, ok2, e end) end)

