local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local _, O, runco = dofile((arg[0]:match(".*/") or "") .. "_yield.lua")
case("yield.cmp", function() return runco(function()
  local o, p = O(), O(); local r = {}
  if o == p then r[#r+1] = "eq" end
  if o < p then r[#r+1] = "lt" end
  if o <= p then r[#r+1] = "le" end
  if o < 1 then r[#r+1] = "lti" end
  if o <= 2.0 then r[#r+1] = "lei" end
  if 1 > o then r[#r+1] = "gti" else r[#r+1] = "ngti" end
  if 1 >= o then r[#r+1] = "gei" end
  local x = (o < p) and "T" or "F"
  return "DONE", table.concat(r, " "), x end) end)
