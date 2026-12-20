-- M9 table track: per-site node caches keyed by the table's node size
-- (GETFIELD/SETFIELD/GETTABUP hit at a cached byte offset; SELF caches
-- the method key's main position in the instance).  Same site, tables of
-- different node sizes and layouts; the method appearing in / vanishing
-- from the instance; tables growing and shrinking between executions.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function filler (t, n, p)  -- n extra keys (changes the node size)
  for i = 1, n do t[(p or "f") .. i] = i end
  return t
end

case("table.sizecache_mixed_sizes", function(it)
  local ts = {}
  for n = 0, 20 do ts[#ts + 1] = filler({ x = n, y = -n }, n * 3) end
  local s = 0
  for r = 1, 3 do
    for i = 1, #ts do
      local t = ts[(i * 7 + r + it) % #ts + 1]
      s = s + t.x * 3 + t.y          -- GETFIELD at one site, many sizes
      t.x = t.x + 1                  -- SETFIELD at one site, many sizes
    end
  end
  return s
end)

local C = {}
C.__index = C
function C:m () return "class " .. tostring(self.v) end
function C:n () return "n" end

case("table.sizecache_self_shadow", function(it)
  local r = {}
  local objs = {}
  for i = 1, 12 do objs[i] = filler(setmetatable({ v = i }, C), i * 2) end
  for k = 1, 30 do
    local o = objs[(k + it) % #objs + 1]
    if k % 5 == 0 then o.m = function (self) return "own " .. self.v end end
    if k % 7 == 0 then o.m = nil end
    if k % 11 == 0 then filler(o, 9, "g" .. k) end      -- grow
    if k % 13 == 0 then for kk in pairs(o) do if kk ~= "v" then o[kk] = nil end end end
    r[#r + 1] = o:m()                -- SELF: absent in instance usually
    r[#r + 1] = o:n()
  end
  return table.concat(r, ",")
end)

case("table.sizecache_self_poly", function(it)
  local A = { __index = nil }; A.__index = A
  function A:get () return "A" .. self.v end
  local B = filler({}, 17, "b"); B.__index = B
  function B:get () return "B" .. self.v end
  local D = setmetatable({}, { __index = function (_, k) return function () return "fn" .. k end end })
  D.__index = D
  local objs = { setmetatable({ v = 1 }, A), setmetatable({ v = 2 }, B),
                 setmetatable(filler({ v = 3 }, 30), A), setmetatable({ v = 4 }, D),
                 { v = 5, get = function (self) return "raw" .. self.v end } }
  local r = {}
  for k = 1, 25 do
    local o = objs[(k * 3 + it) % #objs + 1]
    r[#r + 1] = o:get()
  end
  if it % 9 == 0 then A.get = nil end   -- method vanishes from the class
  local ok, e = pcall(function () return objs[1]:get() end)
  A.get = function (self) return "A" .. self.v end
  return table.concat(r, ","), ok, e
end)

case("table.sizecache_globals", function(it)
  -- GETTABUP/SETTABUP on _ENV while _ENV grows
  for i = 1, (it % 4) * 10 do _ENV["sizecache_g" .. it .. "_" .. i] = i end
  sizecache_v = (sizecache_v or 0) + 1
  return sizecache_v > 0, type(print)
end)
