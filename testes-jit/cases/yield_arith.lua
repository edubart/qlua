local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local _, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.arith", function() return runco(function()
  local o = O(); local i = 3
  local r = {o + 1, 1 + o, o - i, o * 2.5, o / o, o % 3, o ^ 2, o // 1, 2 & o, o | 1,
             o ~ i, o << 1, 1 >> o, -o, ~o, #o}
  return "DONE", table.concat(r, " ") end) end)
