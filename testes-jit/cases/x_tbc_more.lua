-- added: to-be-closed variables in loops with break/goto/return, error in __close
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function mk(log, n) return setmetatable({}, {__close = function(_, e) log[#log+1] = n .. (e and ":" .. tostring(e) or "") end}) end
case("tbc.loop_break", function()
  local log = {}
  for i = 1, 5 do local c <close> = mk(log, i); if i == 3 then break end end
  return table.concat(log, ",")
end)
case("tbc.goto_out", function()
  local log = {}
  do local a <close> = mk(log, "a"); goto out end
  ::out::
  return table.concat(log, ",")
end)
case("tbc.err_in_close", function()
  local log = {}
  local ok, e = pcall(function()
    local a <close> = mk(log, "a")
    local b <close> = setmetatable({}, {__close = function() error("CE", 0) end})
    return 1
  end)
  return ok, e, table.concat(log, ",")
end)
case("tbc.multret_survives", function()
  local log = {}
  local function f() local a <close> = mk(log, "a"); return 1, 2, 3 end
  return select("#", f()), f(), table.concat(log, ",")
end)
case("tbc.generic_for_close", function()
  local log = {}
  local function iter(_, i) if i < 4 then return i + 1 end end
  for i in iter, nil, 0, mk(log, "for") do if i == 2 then break end end
  return table.concat(log, ",")
end)
