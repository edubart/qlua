local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("debug.upvaluejoin_midloop", function()
  local a, b = 1, 100
  local function get() return a end
  local function other() return b end
  local s = 0
  for i = 1, 6 do s = s + get(); if i == 3 then debug.upvaluejoin(get, 1, other, 1) end end
  return s
end)
