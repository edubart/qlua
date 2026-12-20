-- integer to decimal text without snprintf (lobject.c 'luaO_int2str'):
-- tostring, '..', and string.format's plain '%d'/'%i' fast path
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
local vals = {0, 1, -1, 9, 10, -10, 99, 100, -100, 12345, -98765, ma, mi,
              ma - 1, mi + 1, 1 << 32, -(1 << 40), 999999999999999999}
case("int2str.tostring", function (it)
  local t = {}
  for i, v in ipairs(vals) do t[i] = tostring(v) .. "|" .. v .. "|" .. (v + it - it) end
  return table.concat(t, ",")
end)
case("int2str.format", function (it)
  local t = {}
  for i, v in ipairs(vals) do
    t[i] = string.format("%d|%i|%5d|%-3d|%03d|%x|%d", v, v, v, v, v, v, v // 1)
  end
  return table.concat(t, ","), string.format("%d", 3.0), string.format("%d", "17"),
         string.format("%d%%d%i", it, -it)
end)
case("int2str.errors", function ()
  return pcall(string.format, "%d", 1.5), pcall(string.format, "%d", "x"),
         pcall(string.format, "%d"), pcall(string.format, "%d", 2^63)
end)
