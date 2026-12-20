-- table.concat array fast path (ltablib.c 'concatarray') and the array
-- growth counting (ltable.c 'numusearray'): boundaries of the fast path
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function mk(n, f)
  local t = {}
  for i = 1, n do t[i] = f(i) end
  return t
end
local one = mk(300, function (i) return string.char(97 + i % 26) end)
local mixed = mk(300, function (i) return string.rep("x", i % 5) end)
local long = mk(40, function (i) return string.rep("L", 30 + i) end)
case("tconcat.one", function () return table.concat(one), #table.concat(one, ",") end)
case("tconcat.seps", function ()
  return table.concat(mixed, "--"), table.concat(mixed, "", 3, 7),
         table.concat(long, "|", 2, 39), table.concat(one, "ab", 300, 300)
end)
case("tconcat.ranges", function ()
  return table.concat(one, ",", 5, 4), table.concat(one, ",", 0, 2),
         table.concat(one, ",", 299, 301)
end)
case("tconcat.empty", function ()
  local e = mk(10, function () return "" end)
  return table.concat(e), table.concat(e, ""), table.concat(e, "."), table.concat({})
end)
case("tconcat.numbers", function ()
  local t = mk(20, function (i) return i % 3 == 0 and i or tostring(i) end)
  t[7] = 1.5
  return table.concat(t, " ")
end)
case("tconcat.bad", function ()
  local t = mk(20, function (i) return tostring(i) end)
  t[13] = {}
  return table.concat(t, " ")
end)
case("tconcat.hashpart", function ()
  local t = {}
  t[3] = "c"; t[2] = "b"; t[1] = "a"; t[5] = "e"; t[4] = "d"
  return table.concat(t, "+"), #t
end)
case("tconcat.meta", function ()
  local t = setmetatable({"a", "b"}, {__index = function (_, k) return "m" .. k end})
  return table.concat(t, ",", 1, 4)
end)
case("array.growth", function (it)
  local t = {}
  for i = 1, 1000 + it do t[i] = i end
  t[500] = nil
  for i = 1, 40 do t[1000 + it + i] = false end
  local u = {}
  for i = 1, 50 do u[i * 2] = i end
  for i = 1, 50 do u[i * 2 - 1] = -i end
  return #t > 0, #u, next({}), select("#", table.unpack(u))
end)
