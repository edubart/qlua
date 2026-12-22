local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("debug.traceback_names", function()
  local tb = {}
  local function grab() tb[#tb+1] = (debug.traceback("", 2):match("\n%s*[^\n]-: in ([^\n]*)")) end
  local m = setmetatable({}, {__add = function() grab(); return 0 end,
                              __index = function() grab() end,
                              __call = function() grab() end})
  local t = {f = function() grab() end}
  local _ = m + 1; _ = m.x; m(); t.f(); t:f()
  for k in function() grab() end do end
  local lf = function() grab() end; lf()
  return table.concat(tb, " | ")
end)
