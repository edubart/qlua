-- runtime: the pooled default allocator (lauxlib.c). Blocks are reused by
-- size class (16..512 bytes) and resized across classes and across the
-- small/large boundary; contents must survive every move.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

-- array part growing 1..600 elements (crosses every class and 512 bytes),
-- then shrinking back through rehash
case("rt.pool.grow_shrink", function(i)
  local t = {}
  for k = 1, 600 do t[k] = k * i end
  local s = 0
  for k = 1, 600 do s = s + t[k] end
  for k = 600, 3, -1 do t[k] = nil end
  t.x = "a"; t.y = "b"; t.z = i   -- forces a rehash (array part shrinks)
  collectgarbage()
  return s, #t, t[1], t[2], t.x, t.y, t.z
end)

-- strings of every length around the class and small/large boundaries
case("rt.pool.strings", function(i)
  local acc, n = {}, 0
  for len = 1, 540, 7 do
    local s = string.rep(string.char(65 + (len + i) % 26), len)
    acc[#acc + 1] = s
    n = n + #s
  end
  collectgarbage()
  local h = 0
  for k = 1, #acc do h = (h * 31 + acc[k]:byte(-1) + #acc[k]) % 1000003 end
  return n, h, #table.concat(acc)
end)

-- buffers (luaL_Buffer boxes) resized small -> large -> exact size
case("rt.pool.buffers", function(i)
  local parts = {}
  for k = 1, 64 + i do parts[k] = tostring(k * 7) end
  local s1 = table.concat(parts, ",")
  local s2 = string.format("%s|%s", s1:sub(1, 300), s1:sub(-200))
  local s3 = (s1:gsub("%d", "x"))
  return #s1, #s2, #s3, s1:sub(1, 20), s3:sub(-10)
end)

-- garbage churn: many short-lived small objects of mixed classes
case("rt.pool.churn", function(i)
  local keep = {}
  for k = 1, 2000 do
    local o = { k, k + 1, tag = "o" .. (k % 50) }
    if k % 97 == 0 then keep[#keep + 1] = o end
    local f = function () return o[1] + i end
    if k % 13 == 0 then keep[#keep + 1] = f end
  end
  collectgarbage()
  local s = 0
  for k = 1, #keep do
    local v = keep[k]
    s = s + (type(v) == "table" and v[2] or v())
  end
  return #keep, s
end)
