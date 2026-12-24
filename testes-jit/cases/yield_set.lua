local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local _, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.set", function() return runco(function()
  local o = O(); o.f = 1; o[1] = 2; o[o] = 3; local k = "z"; o[k] = 4
  return "DONE", rawget(o, "f"), rawget(o, 1), rawget(o, "z") end) end)
