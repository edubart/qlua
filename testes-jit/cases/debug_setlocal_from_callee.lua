local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("debug.setlocal_from_callee", function()
  local function poke() debug.setlocal(2, 1, 1000) end
  local acc = 0
  for i = 1, 10 do acc = acc + i; if i == 5 then poke() end end
  return acc
end)
