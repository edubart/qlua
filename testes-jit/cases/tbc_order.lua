local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("tbc.order", function()
  local log = {}
  local function mk(n) return setmetatable({}, {__close = function(_, e) log[#log+1] = n .. tostring(e) end}) end
  local ok, e = pcall(function()
    local a <close> = mk("a"); local b <close> = mk("b"); error("E", 0)
  end)
  do local c <close> = mk("c"); local d <close> = false end
  return table.concat(log, ","), ok, e
end)

