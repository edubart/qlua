-- added: deep non-tail Lua recursion, C-stack overflow through metamethods
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function sum(n) if n == 0 then return 0 end return n + sum(n - 1) end
case("deep.lua_recursion", function(i) return sum(10000 + i % 2) end)
case("deep.cstack_mm", function()
  local t = setmetatable({}, {}); getmetatable(t).__index = function(s, k) return s[k] end
  local ok, e = pcall(function() return t.x end)
  return ok, (tostring(e):gsub("^.-:%d+: ", ""))
end)
