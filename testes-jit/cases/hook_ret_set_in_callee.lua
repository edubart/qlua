local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("hook.ret_set_in_callee", function()
  local ev = {}
  local function g() debug.sethook(function(e) ev[#ev + 1] = e end, "r") end
  local function f0() g() end            -- RETURN0
  local function f1() g(); return 1 end  -- RETURN1
  local function fn() g(); return 1, 2 end
  f0(); debug.sethook(); f1(); debug.sethook(); fn(); debug.sethook()
  return table.concat(ev, ",")
end)
