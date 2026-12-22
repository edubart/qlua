local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("upv.break_closes", function()
  local f
  while true do local x = 5; f = function() return x end; break end
  return f()
end)
