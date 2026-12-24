local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
case("stack.varargs_big", function()
  local function va(...) deep(500); return select("#", ...), (select(250, ...)) end
  local t = {}; for i = 1, 255 do t[i] = i end
  return va(table.unpack(t))
end)
