-- M10 table track: integer-key reads outside the array part of a table
-- with no hash part ('{}', '{1,2}') read nil inline when the table has no
-- metatable.  Boundaries: a metatable with/without __index (function or
-- table), keys 0, negative, asize+1, huge; the key living in the hash
-- part (t[-1] = x, t[100] = x) once the table has one; GETI and GETTABLE.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function probe (t, k)
  return tostring(t[1]) .. tostring(t[3]) .. tostring(t[0]) ..
         tostring(t[k]) .. tostring(t[-k])
end

case("table.absent_int_plain", function(it)
  local r = {}
  local ts = { {}, { 7 }, { 1, 2 }, {}, {} }
  ts[4][-1] = "neg"; ts[5][100] = "far"
  for i = 1, #ts do
    r[#r + 1] = probe(ts[i], it % 4) .. probe(ts[i], 100) ..
                probe(ts[i], math.mininteger)
  end
  return table.concat(r, "|")
end)

local MI = { __index = function (t, k) return "mi" .. tostring(k) end }
local MT = { __index = { [0] = "z", [1] = "one", [3] = "three", [100] = "h" } }
local ME = {}  -- metatable without __index

case("table.absent_int_meta", function(it)
  local r = {}
  local ts = { setmetatable({}, MI), setmetatable({}, MT),
               setmetatable({}, ME), setmetatable({ 5 }, MI) }
  if it % 3 == 0 then ts[#ts + 1] = {} end
  for i = 1, #ts do
    r[#r + 1] = probe(ts[i], it % 3) .. probe(ts[i], 100)
  end
  return table.concat(r, "|")
end)

case("table.absent_int_mutate", function(it)
  local t = {}
  local s = ""
  for i = 1, 6 do
    s = s .. tostring(t[1]) .. tostring(t[2])
    if i == 2 then t[2] = i end
    if i == 3 then setmetatable(t, MI) end
    if i == 4 then setmetatable(t, nil) end
    if i == 5 then t[1] = it end
  end
  return s
end)
