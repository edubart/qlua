-- added: hooks toggled in hot loops (count hook on/off repeatedly, line hook across calls)
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("hook.toggle_many", function()
  local n = 0
  for i = 1, 200 do
    if i % 50 == 0 then debug.sethook(function() n = n + 1 end, "", 7) end
    if i % 50 == 25 then debug.sethook() end
  end
  debug.sethook()
  return n > 0
end)
case("hook.return_count", function()
  local r = 0
  local function f(x) return x + 1 end
  debug.sethook(function(e) if e == "return" then r = r + 1 end end, "r")
  local s = 0; for i = 1, 20 do s = f(s) end
  debug.sethook()
  return s, r
end)
