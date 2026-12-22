local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("debug.currentline_in_mm", function()
  local L = {}
  local m = setmetatable({}, {__index = function() L[#L+1] = debug.getinfo(2, "l").currentline end,
                              __add = function() L[#L+1] = debug.getinfo(2, "l").currentline; return 0 end})
  local base = debug.getinfo(1, "l").currentline
  local x = m.a
  local y = m + 1
  local z = 1 + m
  for i = 1, #L do L[i] = L[i] - base end
  return table.concat(L, ",")
end)
