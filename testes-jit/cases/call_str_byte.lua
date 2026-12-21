-- string.byte(s, i) computed inline by compiled calls (CALL__ibyte):
-- positions in and out of range at both ends (0, len, len + 1, -len,
-- -len - 1, extreme integers), the method form, long strings, embedded
-- zeros and high bytes, arguments that need coercion (number subject,
-- float or string index: normal call), errors, and string.byte rebound
-- to other functions; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local byte = string.byte

case("strbyte.positions", function(it)
  local s = "hello\0\255"
  local r = {}
  for _, i in ipairs{1, 5, 6, 7, 8, 9, 0, -1, -7, -8, -9,
                     math.maxinteger, math.mininteger, -math.maxinteger} do
    local v = byte(s, i)
    r[#r + 1] = tostring(v)
  end
  return table.concat(r, ",")
end)

case("strbyte.empty_and_long", function(it)
  local long = string.rep("abc", 30) .. it
  local x = byte("", 1)
  local y = byte("", 0)
  return x, y, byte(long, #long), byte(long, 50), byte(long, -#long)
end)

case("strbyte.method", function(it)
  local s = "xyz" .. it
  return s:byte(2), s:byte(-1), s:byte(10), ("q"):byte(1)
end)

case("strbyte.coercions", function(it)
  return byte(12345, 2), byte("abc", 2.0), byte("abc", "3"),
         byte("abc", 1 + it * 0.0)
end)

case("strbyte.errors", function(it)
  local ok1, e1 = pcall(byte, {}, 1)
  local ok2, e2 = pcall(function(s) return byte(s, 1.5) end, "abc")
  local ok3, e3 = pcall(function(s) return byte(s, {}) end, "abc")
  return ok1, e1, ok2, e2, ok3, e3
end)

case("strbyte.rebound", function(it)
  local f = byte
  local r = {}
  for k = 1, 4 do
    local v = f("abc", k)
    r[#r + 1] = tostring(v)
    if k == 2 then f = function(s, i) return i * 10 end end
    if k == 3 then f = string.sub end
  end
  return table.concat(r, ",")
end)

case("strbyte.multiple_wanted", function(it)
  local a, b = byte("abc", 2)          -- C == 3: not the intrinsic
  local t = {byte("abc", 1)}           -- C == 0
  local u = byte("abcdef", 2, 4)       -- B == 4
  return a, b, #t, u
end)

case("strbyte.loop", function(it)
  local s = string.rep("The quick brown fox. ", 20)
  local sum = 0
  for i = -5, #s + 5 do sum = sum + (byte(s, i) or 1000) end
  return sum
end)
-- a site named 'byte' whose callee is another C function of two
-- arguments: the identity guard sends it to the real call
case("strbyte.ident", function(it)
  local t = {}
  for _, g in ipairs{string.rep, string.byte, math.max, string.sub} do
    local byte = g
    local r = byte("abc", 1 + it % 3)
    t[#t + 1] = tostring(r)
  end
  return table.concat(t, " ")
end)
