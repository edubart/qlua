local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("call.vararg_tab_badn", function()
  local function f(...t) t.n = -1; return ... end
  return f(1, 2, 3)
end)
