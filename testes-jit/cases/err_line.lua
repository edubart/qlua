local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.line", function(i)
  local a = 1
  local b = nil
  return a + b    -- line number must be this line
end)

