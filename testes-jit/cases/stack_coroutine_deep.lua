local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
case("stack.coroutine_deep", function()
  local co = coroutine.wrap(function(n) local s = 0; for i = 1, n do s = s + deep(200); coroutine.yield(s) end return "end" end)
  local r; for i = 1, 4 do r = co(4) end; return r
end)

