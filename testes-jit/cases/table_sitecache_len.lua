-- M5 table track: per-site node cache (NCACHE) of GETFIELD/SELF/GETTABUP/
-- SETFIELD/SETTABUP, and the inline OP_LEN; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function mk (n, prefix)
  local t = {}
  for i = 1, n do t[(prefix or "f") .. i] = i end
  return t
end

case("cache.poly_layouts", function(it)
  -- one site sees tables where 'f5' lives in different nodes
  local ts = { mk(7), mk(30), mk(3), mk(7, "g"), {f5 = "only"}, mk(7) }
  ts[4].f5 = "late"
  local s = {}
  for r = 1, 3 do
    for i = 1, #ts do s[#s + 1] = tostring(ts[i].f5) end
  end
  return table.concat(s, ",")
end)

case("cache.shrink_and_grow", function(it)
  -- the cached index can exceed the node mask after a rehash shrinks the
  -- hash part; the key moves when the table grows
  local t = mk(60)
  local out = {}
  for r = 1, 4 do
    out[#out + 1] = tostring(t.f50)
    if r == 1 then
      for i = 1, 60 do if i ~= 50 then t["f" .. i] = nil end end
      for i = 1, 40 do t[i] = i end   -- forces a rehash
      collectgarbage()
    elseif r == 2 then
      for i = 1, 100 do t["h" .. i] = i end
    elseif r == 3 then
      t.f50 = nil
    end
  end
  return table.concat(out, ",")
end)

case("cache.dead_and_reinserted", function(it)
  local t = mk(7)
  local out = {}
  for r = 1, 6 do
    out[#out + 1] = tostring(t.f3) .. "/" .. tostring(t.f6)
    if r == 2 then t.f3 = nil; t.f6 = nil; collectgarbage() end
    if r == 3 then t.zz1 = 1; t.zz2 = 2; t.f6 = "six" end
    if r == 4 then t.f3 = "three" end
    t.f6 = (t.f6 or "n") .. "."          -- SETFIELD on the same keys
  end
  return table.concat(out, ",")
end)

case("cache.set_poly", function(it)
  local ts = { mk(7), mk(30), {}, mk(7, "g"), setmetatable({}, {
    __newindex = function (t, k, v) rawset(t, k, "mm" .. v) end }) }
  for r = 1, 3 do
    for i = 1, #ts do ts[i].f5 = r end
  end
  local s = {}
  for i = 1, #ts do s[#s + 1] = tostring(ts[i].f5) end
  return table.concat(s, ",")
end)

local A = {}; A.__index = A
function A:m () return "A" .. self.v end
function A:n () return "An" end
local B = {}; B.__index = B
B.x1, B.x2, B.x3, B.x4, B.x5 = 1, 2, 3, 4, 5
function B:m () return "B" .. self.v end
local C = setmetatable({}, {__index = function (t, k) return function (self) return "C" .. k end end})
C.__index = C

case("cache.class_poly", function(it)
  local objs = { setmetatable({v = 1}, A), setmetatable({v = 2}, B),
                 setmetatable({v = 3, m = function () return "own" end}, A),
                 setmetatable({v = 4}, C), setmetatable({}, {__index = A}) }
  local s = {}
  for r = 1, 2 do
    for i = 1, #objs do
      local ok, v = pcall(function () return objs[i]:m() end)
      s[#s + 1] = tostring(v)
    end
  end
  if it == 30 then A.m = nil; A.mm = 1 end   -- class changes while hot
  return table.concat(s, ",")
end)

case("cache.globals", function(it)
  local out = {}
  for i = 1, 3 do
    _G["glob_" .. (it % 7)] = it
    out[#out + 1] = tostring(glob_1) .. tostring(glob_3)
    glob_x = (glob_x or 0) + 1
  end
  if it % 10 == 0 then
    for i = 1, 50 do _G["junk" .. i] = (it % 20 == 0) and i or nil end
  end
  return table.concat(out, ","), glob_x
end)

case("len.borders", function(it)
  local out = {}
  local t = {}
  for i = 1, 40 do t[#t + 1] = i; out[#out + 1] = #t end
  t[41] = 1; t[42] = 2; out[#out + 1] = #t   -- hint+2 border
  t[42] = nil; t[41] = nil; out[#out + 1] = #t
  t[40] = nil; out[#out + 1] = #t            -- border below the hint
  local u = {1, 2, 3, nil, 5}
  out[#out + 1] = #u
  u[4] = 4; out[#out + 1] = #u
  local w = table.move({}, 1, 0, 1, {})
  for i = 1, 8 do w[i] = i end               -- t[asize] present
  out[#out + 1] = #w
  w[9] = 9; out[#out + 1] = #w               -- continues in the hash part
  out[#out + 1] = #{} .. "," .. #{n = 1} .. "," .. #"abc" .. "," ..
                  #string.rep("x", 100)
  return table.concat(out, " ")
end)

-- the inline '#' with a valid length hint on a table whose metatable
-- gains and loses __len (mutant t1.len.mt: the cached absence of __len
-- in the metatable's flags is the only thing that sends it to __len)
case("len.metatable_hint", function(it)
  local mt = {}
  local t = setmetatable({}, mt)
  for i = 1, 10 do t[i] = i end
  local out = {}
  for r = 1, 5 do
    out[#out + 1] = #t               -- first: luaH_getn sets the hint
    if r == 2 then mt.__len = function () return 42 end end
    if r == 3 then mt.__len = nil end
    if r == 4 then t[11] = 11 end
  end
  return table.concat(out, " ")
end)

case("len.metatable", function(it)
  local mt = {}
  local t = setmetatable({1, 2, 3}, mt)
  local out = {}
  for r = 1, 4 do
    out[#out + 1] = #t
    if r == 2 then mt.__len = function () return 42 end end
    if r == 3 then mt.__len = nil end
  end
  local ok, err = pcall(function () return #it end)
  out[#out + 1] = tostring(err)
  return table.concat(out, " ")
end)
