local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("call.vararg_tab", function()
  local function f(a, ...t) t[1] = "changed"; return a, t.n, ..., select("#", ...) end
  return f(1, 2, 3)
end)
