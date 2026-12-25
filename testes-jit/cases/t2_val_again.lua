-- an instruction that is refused after it has entered the function that it calls, or
-- before its first value: the region goes on from where that instruction began
local seen = 0
local function count (...) seen = seen + select("#", ...) end
local function message (e) return (tostring(e):gsub("^.-:%d+: ", "")) end
local function protected (f, ...)
  local r = table.pack(pcall(f, ...))
  if r[1] then count("ok", table.unpack(r, 2, r.n)) else count("err", message(r[2])) end
  return r[1], r[2]
end
local id = 0
local function named (t) id = id + 1; t.id = id; return t end
local Base = {}; Base.__index = Base
function Base.new (x, y) return setmetatable(named({x = x, y = y}), Base) end
local o1, o2, o3 = Base.new(1, 2), Base.new(3, 4.5), named({x = 1, y = 2, n = 3})
local function all (i)
  for _, o in ipairs({o1, o2, o3, o1, o2}) do seen = seen + o.id end
  protected(function () protected(function () local a, b = 7, -1; return a // b end) end)
  protected(function () protected(function () local a, b = -2.5, 0.0; return a < b end) end)
  protected(function () protected(error, "e") end)
  return protected(function ()
    local c = i
    local f = function (d) c = c + d; return c end
    return f(1) + f(i) + c
  end)
end
for i = 1, 300 do
  if i % 16 == 0 then print(seen, all(i)) end
end
