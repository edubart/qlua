local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("hook.call", function()
  local n = 0
  local function f(a) return a end
  debug.sethook(function(e) n = n + 1 end, "c")
  for i = 1, 10 do f(i) end
  debug.sethook()
  return n
end)

