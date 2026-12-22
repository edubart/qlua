local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("gc.weak_after_scope", function()
  local w = setmetatable({}, {__mode = "v"})
  local function f()
    do local a, b, tmp = 1, 2, {}; w[1] = tmp end   -- tmp's slot is dead now
    collectgarbage(); collectgarbage()
    return w[1] == nil
  end
  return f()
end)
