-- OP_NEWTABLE builds the parts of a small table itself (luaJ_h_newtable):
-- the memory of each shape (array items x fields) must be the one of stock
-- Lua, and the table must work as one from luaH_resize, also when it grows.
-- Mutation point t1.newtable.lastfree (8 fields or more)
local function shape (na, nh)
  local t = {}
  for i = 1, na do t[#t + 1] = tostring(i * 10) end
  for i = 1, nh do t[#t + 1] = "k" .. i .. " = " .. i end
  return assert(load("return function () local t = {" ..
                     table.concat(t, ", ") .. "} return t end"))()
end
local function sum (t)
  local n, s = 0, 0
  for _, v in pairs(t) do n = n + 1; s = s + v end
  return n .. "/" .. s
end
for _, nh in ipairs{0, 1, 2, 3, 4, 5, 7, 8, 9, 16, 17} do
  local r = {}
  for _, na in ipairs{0, 1, 2, 3, 4, 7, 50, 1100} do
    local f = shape(na, nh)
    for i = 1, 3 do f() end  -- compile at any threshold
    collectgarbage(); collectgarbage("stop")
    local before = collectgarbage("count")
    local t = f()
    local size = math.tointeger((collectgarbage("count") - before) * 1024)
    collectgarbage("restart")
    local s, len = sum(t), #t
    for i = 1, 20 do t["n" .. i] = i; t[na + i] = i end
    for i = 1, nh do t["k" .. i] = nil end
    for i = 1, 20 do t["m" .. i] = i end
    r[#r + 1] = size .. ":" .. len .. ":" .. s .. ":" .. sum(t)
  end
  print(nh, table.concat(r, " "))
end
