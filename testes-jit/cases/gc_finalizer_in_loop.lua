local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("gc.finalizer_in_loop", function()
  local n = 0
  for i = 1, 50 do setmetatable({}, {__gc = function() n = n + 1 end}) end
  collectgarbage(); collectgarbage()
  return n
end)

