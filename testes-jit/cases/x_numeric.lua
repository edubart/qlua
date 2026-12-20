-- added: integer/float corner cases
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
case("num.divmod_zero", function(i) local z = i - i; return pcall(function() return 1 % z end), 1.0 % z, -1 // 0.0, 0.0 / z end)
case("num.minint", function() return mi // -1, mi % -1, math.abs(mi), mi - 1, -mi == mi, mi // 1.0 end)
case("num.tointeger", function() return math.tointeger(2^63), math.tointeger(-2^63), math.tointeger("8"), 3.0 | 0, pcall(function() return 2^63 | 0 end) end)
case("num.str2num", function() return 0x7fffffffffffffff + 1, 0xffffffffffffffff, tonumber("9223372036854775808"), tonumber("0x1p4"), tonumber("  10  ", 16) end)
case("num.float_cmp_int", function() return ma < 2^63, ma + 1.0 == 2^63, mi == -2^63, 2^53 + 1 == (2^53 | 0) + 1, math.ult(1, -1) end)
case("num.for_limits", function()
  local c = 0; for i = ma - 1, ma do c = c + 1 end
  local d = 0; for i = mi, mi + 2 do d = d + 1 end
  local e = 0; for i = 1, 0 do e = e + 1 end
  local f = 0; for i = 3, 1, -1 do f = f + i end
  local g = 0; for i = 1.0, 2.0, 0.25 do g = g + 1 end
  return c, d, e, f, g
end)
