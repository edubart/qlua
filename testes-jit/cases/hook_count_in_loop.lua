local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("hook.count_in_loop", function()
  local hit
  local ok, e = pcall(function()
    local i = 0
    while true do
      i = i + 1
      if i == 500 then debug.sethook(function() debug.sethook(); hit = i; error("stop") end, "", 1) end
    end
  end)
  debug.sethook()
  return hit, (tostring(e):gsub("^.-:%d+: ", ""))
end)
