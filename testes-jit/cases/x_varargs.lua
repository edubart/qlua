-- added: varargs with nils, select negative, pack/unpack, vararg in table ctor
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function va(...) return select("#", ...), ... end
case("va.nils", function() return va(nil, nil, nil) end)
case("va.select_neg", function() return select(-1, 1, 2, 3), select(-3, 1, 2, 3) end)
case("va.select_bad", function() return pcall(select, -4, 1, 2, 3) end)
case("va.ctor", function(i) local function f(...) return {..., i}, {i, ...} end
  local a, b = f(1, 2, 3); return #a, #b, a[2], b[4] end)
case("va.unpack_range", function() return table.unpack({1, 2, 3, 4, 5}, 2, 4) end)
case("va.many", function() local t = {}; for i = 1, 240 do t[i] = i end
  local function f(...) local a, b = ...; return select("#", ...), a, b, (select(240, ...)) end
  return f(table.unpack(t)) end)
