local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("upv.fresh_per_iter", function()
  local fs = {}
  for i = 1, 3 do local j = i * 10; fs[i] = function() j = j + 1; return i, j end end
  local r = {}; for k = 1, 3 do local a, b = fs[k](); r[#r+1] = a .. ":" .. b end
  return table.concat(r, " ")
end)
