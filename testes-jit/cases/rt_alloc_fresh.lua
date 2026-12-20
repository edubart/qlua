-- runtime: allocation fast paths. 'luaH_resize' on a fresh empty table
-- (constructors with array and/or hash sizes, table.move/SETLIST into {}),
-- integer reads from a table with no hash part (dummy node), and the
-- inline pool paths in luaM_malloc_/luaM_free_ (lmem.c) under GC churn.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

-- constructors of every shape: array only, hash only, both, sizes crossing
-- the 'lastfree' limit of the hash part
case("rt.fresh.ctor_shapes", function(i)
  local a = { i, i + 1 }
  local h = { x = i, y = i * 2 }
  local b = { i, x = i, [3] = i + 3, i + 2 }
  local big = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10,
    a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, k = 9 }
  b[10] = "ten"; h[1] = "one"; a.z = "zed"
  local n = 0
  for _ in pairs(big) do n = n + 1 end
  return a[1], a[2], a.z, #a, h.x, h.y, h[1], b[1], b[2], b[3], b.x, b[10],
         n, #big, big.k
end)

-- integer keys on tables with no hash part (dummy node): absent reads,
-- negative and huge keys, then the first insert into the hash part
case("rt.fresh.dummy_int", function(i)
  local e = {}
  local r, n = {}, 0
  local function add(v) n = n + 1; r[n] = v end
  add(e[1]); add(e[0]); add(e[-1]); add(e[i]); add(e[math.maxinteger])
  add(e[math.mininteger]); add(rawget(e, 2)); add(#e); add(next(e))
  local a = { i, i }
  add(a[3]); add(a[-i]); add(a[1 << 40])
  e[-i] = "neg"; e[1 << 40] = "big"; a[5] = "five"
  add(e[-i]); add(e[1 << 40]); add(a[5]); add(a[3]); add(e[1])
  add(select("#", table.unpack(a, 1, 5)))
  return table.unpack(r, 1, n)
end)

-- lots of short-lived small objects of mixed sizes (tables, closures,
-- strings) with collections in between; checks contents survive reuse
case("rt.fresh.churn", function(i)
  local keep = {}
  local s = 0
  for k = 1, 300 do
    local t = { k, { k + 1 }, {}, function() return k + i end }
    t.s = tostring(k * i) .. "x"
    if k % 7 == 0 then keep[#keep + 1] = t end
    s = s + t[1] + t[2][1] + t[4]() + #t.s + (t[3][1] or 0)
    if k % 97 == 0 then collectgarbage("step", 0) end
  end
  collectgarbage()
  local c = 0
  for _, t in ipairs(keep) do c = c + t[1] + t[2][1] + t[4]() + #t.s end
  return s, c, #keep
end)
