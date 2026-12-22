-- may crash (a build with assertions stops at the loop's next iteration)
-- a metamethod gives the integer loop variable of its caller a float
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local at
local function set (b)
  if b ~= at then return end
  for i = 1, 100 do
    local name = debug.getlocal(3, i)
    if not name then break end
    if name == "i" then debug.setlocal(3, i, 2.5) end
  end
end
local C = setmetatable({}, {__index = function (t, k) set(k); return 1 end,
                            __add = function (a, b) set(b); return 1 end})
local function byindex (c, n)
  local x = 0
  for i = 1, n do x = x + c[i]; x = x + i end
  return x
end
local function byadd (c, n)
  local x = 0
  for i = 1, n do x = x + (c + i); x = x + i end
  return x
end
M.hot("index", function (it) at = it > 20 and 5 or 0; return byindex(C, 10) end)
M.hot("add", function (it) at = it > 20 and 5 or 0; return byadd(C, 10) end)
