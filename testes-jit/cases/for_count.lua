-- how many turns a loop has: steps that are powers of 2, small, or neither
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
local function turns(a, b, c)
  local n, last = 0, nil
  for v = a, b, c do n = n + 1; last = v end
  return n, last
end
for _, c in ipairs{1, 2, 3, 4, 6, 7, 1 << 33, 3 << 33, ma, mi} do
  case("for.count." .. c, function()
    local t = {}
    for lim = 0, 13 do t[#t + 1] = table.concat({turns(1, lim, c)}, ":") end
    for lim = 0, 13 do t[#t + 1] = table.concat({turns(1, -lim, -c)}, ":") end
    return table.concat(t, " ")
  end)
end
case("for.count.wide", function()
  return turns(mi, ma, 1 << 61), turns(ma, mi, -(1 << 61)),
         turns(1, 100 << 32, 7 << 32), turns(100 << 32, 1, -(7 << 32)),
         turns(mi, ma, 5 << 60), turns(ma, mi, mi), turns(1, 5 << 32, 1 << 31)
end)
