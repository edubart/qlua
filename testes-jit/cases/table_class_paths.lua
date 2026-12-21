-- M10 table track: the class idiom paths of GETFIELD and SELF.
-- SELF takes a cached method node with a combined key/value tag check
-- (short-string key holding a Lua function) and a cached '__index' node
-- (short-string key holding a table); GETFIELD caches the main position
-- of an absent field in the class.  Boundaries: methods that are C
-- functions, tables or absent; '__index' removed, replaced by a function,
-- set to nil and back; the class rehashed (grown) between executions; the
-- field appearing in the class, then in the instance; the class getting
-- its own metatable (the chain continues one level up).
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function filler (t, n, p)
  for i = 1, n do t[(p or "k") .. i] = i end
  return t
end

case("table.class_self_kinds", function(it)
  local C = {}
  C.__index = C
  function C:m () return "lua" .. tostring(self.v) end
  local o = setmetatable({ v = it }, C)
  local r = {}
  for k = 1, 24 do
    local ok, x = pcall(function () return o:m() end)
    r[#r + 1] = tostring(ok) .. ":" .. tostring(x)
    if k == 4 then C.m = rawlen end                   -- C function method
    if k == 6 then C.m = setmetatable({}, { __call = function () return "tcall" end }) end
    if k == 8 then C.m = nil end                      -- absent: error
    if k == 9 then C.m = function () return "back" end end
    if k == 11 then filler(C, 40, "g" .. k) end        -- class rehash
    if k == 13 then C.__index = function (_, key) return function () return "fn" .. key end end end
    if k == 15 then C.__index = nil end                -- no __index: error
    if k == 16 then C.__index = C end
    if k == 18 then o.m = function () return "own" end end
    if k == 20 then o.m = nil end
    if k == 22 then rawset(C, "__index", { m = function () return "other" end }) end
  end
  return table.concat(r, " ")
end)

case("table.class_field_absent", function(it)
  local Base = { inherited = "base" }
  Base.__index = Base
  local C = setmetatable({}, Base)
  C.__index = C
  local objs = {}
  for i = 1, 4 do objs[i] = setmetatable({ id = i, link = (i % 2 == 0) and i or nil }, C) end
  local r = {}
  for k = 1, 30 do
    local o = objs[(k + it) % #objs + 1]
    r[#r + 1] = tostring(o.link) .. tostring(o.missing) .. tostring(o.inherited)
    if k == 5 then C.missing = "inclass" end
    if k == 8 then C.missing = nil end
    if k == 10 then filler(C, 30, "h" .. k) end
    if k == 12 then o.missing = "inst" end
    if k == 14 then setmetatable(C, nil) end          -- chain ends at C
    if k == 17 then setmetatable(C, Base) end
    if k == 20 then Base.missing = "inbase" end
    if k == 23 then o.link = nil end
    if k == 25 then C.link = "clink" end
  end
  return table.concat(r, ",")
end)

-- an '__index' whose node holds a key with the same bits as an integer
-- (the tag check is what tells them apart) and metatables of many sizes
case("table.class_mt_sizes", function(it)
  local r = {}
  for n = 0, 12 do
    local C = filler({}, n * 3, "m")
    C.__index = { f = function () return n end }
    local o = setmetatable({}, C)
    r[#r + 1] = o:f() + (o.x or 0)
  end
  return table.concat(r, ",")
end)
