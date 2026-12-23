-- rxi's json.lua: its tests, and round trips of nested data
package.path = "../_vendor/json/?.lua;" .. package.path
dofile "../_vendor/json/test.lua"
local json = require "json"
local function rnd(s) return function(n) s = (s * 1103515245 + 12345) & 0x7fffffff; return s // 65536 % n end end
local r = rnd(42)
local function gen(d)
  local k = r(d > 0 and 7 or 5)
  if k == 0 then return r(2) == 1 elseif k == 1 then return r(100000) - 50000
  elseif k == 2 then return (r(1000) - 500) / 8 elseif k == 3 then return ("é\n\"\\\0\u{20ac}x"):sub(1, r(12))
  elseif k == 4 then return "key" .. r(50) end
  local t = {}
  for i = 1, r(6) + 1 do if k == 5 then t[i] = gen(d - 1) else t["f" .. i] = gen(d - 1) end end
  return t
end
local function same(a, b)
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
local bytes = 0
for i = 1, 300 do
  local v = {gen(5)}
  local ok, s = pcall(json.encode, v)
  if ok then
    bytes = bytes + #s
    if not same(v, json.decode(s)) then print("round trip", i, s) end
  else print(i, s) end
end
print("bytes", bytes)
for _, s in ipairs{'{"a":1,}', "[1,2", '"\\q"', "nul", '{"a" 1}', "[1]x", '"\1"', "", "[01a]", '{1:2}'} do
  local ok, v = pcall(json.decode, s)
  print(s, ok, ok and type(v) or v)
end
