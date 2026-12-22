local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local _, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.close", function() return runco(function()
  do local a <close> = O(); local b <close> = O() end
  local function f() local c <close> = O(); return 1, 2, 3 end
  return "DONE", f() end) end)
