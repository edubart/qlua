-- string.char(c) through compiled calls (once inline, CALL__intr1; removed
-- in M18 with the one-byte string table): every
-- byte value, the range boundaries (-1, 0, 255, 256, extreme integers:
-- errors from the C function), arguments that need coercion (float or
-- string: normal call), results used as table keys and compared with
-- other one-byte strings, string.char rebound to other functions, and
-- method calls through SELF (plain CALL variants); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local char = string.char

case("strchar.all_bytes", function(it)
  local t = {}
  for c = 0, 255 do t[#t + 1] = char(c) end
  local s = table.concat(t)
  local same = true
  for c = 0, 255 do
    local x = char(c)
    if x ~= string.sub(s, c + 1, c + 1) or #x ~= 1 then same = false end
  end
  return #s, same, string.byte(s, 1), string.byte(s, 256)
end)

case("strchar.keys", function(it)
  local t = {}
  for c = 97, 122 do t[char(c)] = c end
  local n = 0
  for k, v in pairs({a = 1, z = 2, ["\0"] = 3}) do
    if t[k] then n = n + t[k] end
  end
  return n, t.a, t.z, rawequal(char(65), "A")
end)

case("strchar.errors", function(it)
  local function c1(x) local r = char(x) return r end
  local r = {}
  for _, v in ipairs{-1, 256, math.maxinteger, math.mininteger, 1000} do
    local ok, e = pcall(c1, v)
    r[#r + 1] = tostring(ok) .. ":" .. tostring(e)
  end
  local ok, e = pcall(c1, {})
  r[#r + 1] = tostring(ok) .. ":" .. tostring(e)
  ok, e = pcall(c1, 65.5)
  r[#r + 1] = tostring(ok) .. ":" .. tostring(e)
  ok, e = pcall(c1, nil)
  r[#r + 1] = tostring(ok) .. ":" .. tostring(e)
  return table.concat(r, "|")
end)

case("strchar.coercions", function(it)
  return char(65.0), char("66"), char(" 67 "), char(68 + it * 0.0),
         char(2^7)
end)

case("strchar.rebound", function(it)
  local f = char
  local r = {}
  for k = 1, 4 do
    local v = f(64 + k)
    r[#r + 1] = tostring(v)
    if k == 2 then f = function(c) return c * 10 end end
    if k == 3 then f = math.abs end
  end
  return table.concat(r, ",")
end)

case("strchar.multiple_wanted", function(it)
  local a, b = char(65)                -- C == 3: not the intrinsic
  local t = {char(66)}                 -- C == 0
  local u = char(67, 68)               -- B == 3
  local v = char()                     -- B == 1
  return a, b, #t, t[1], u, v
end)

case("strchar.method_calls", function(it)
  -- 'obj:m(x)' uses the plain CALL variants even when m is string.char
  local obj = {m = function(self, x) return x + 1 end, c = string.char,
               a = math.abs}
  local s = 0
  for i = 1, 10 do s = s + obj:m(i) end
  local ok, e = pcall(function() return obj:c(65) end)
  local ok2, e2 = pcall(function() return obj:a() end)
  local ok3, v3 = pcall(function() return ("x"):rep(3) end)
  return s, ok, e, ok2, e2, ok3, v3
end)
