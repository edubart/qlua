local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local _, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.concat", function() return runco(function()
  local o = O(); local a = "a" .. o .. "b" .. 1 .. o .. 2.5
  return "DONE", a end) end)
