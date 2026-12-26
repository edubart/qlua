-- table.sort: what a return hook is told is the same with and without an
-- order function (ljit_table.h leaves the stack as Lua's own sort does)
local function returns (f, ...)
  local log = {}
  debug.sethook(function ()
    local i = debug.getinfo(2, "Sfr")
    if i.func == table.sort then log[#log + 1] = i.ftransfer .. "/" .. i.ntransfer end
  end, "r")
  f(...)
  debug.sethook()
  return table.concat(log, " ")
end

local function lt (a, b) return a < b end
for _, items in ipairs{{}, {1}, {2, 1}, {3, 1, 2}, {"b", "a"}, {2.5, 1.5}, {2, 1.5}} do
  print(#items, returns(table.sort, {table.unpack(items)}),
        returns(table.sort, {table.unpack(items)}, lt),
        returns(table.sort, {table.unpack(items)}, nil))
end
