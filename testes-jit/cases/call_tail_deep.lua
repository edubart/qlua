local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("call.tail_deep", function()
  local function tr(n, acc) if n == 0 then return acc end return tr(n - 1, acc + 1) end
  return tr(200000, 0)
end)
