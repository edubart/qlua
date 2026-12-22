local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local _, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.gettabup", function() return runco(function()
  local _ENV = O(); local a = zzz; return "DONE", a end) end)
