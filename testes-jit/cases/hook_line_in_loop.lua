local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("hook.line_in_loop", function()
  local lines = {}
  local base = debug.getinfo(1, "l").currentline
  local function f()
    for i = 1, 3 do
      if i == 2 then debug.sethook(function(_, l) lines[#lines + 1] = l - base end, "l") end
      local x = i * 2
    end
  end
  f(); debug.sethook()
  return table.concat(lines, ",")
end)
