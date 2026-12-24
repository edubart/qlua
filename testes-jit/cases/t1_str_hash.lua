-- The hash of a string (luaS_hash, 'luaS_hashchar'): however a string was made,
-- short or long, it is the same key; keys that differ in one byte are two.
local N = 90
local base = {}
for i = 1, N do base[i] = string.char(i * 37 % 256) end
local all = table.concat(base)
local t, n = {}, 0
for l = 0, N do t[all:sub(1, l)] = l end
for _ in pairs(t) do n = n + 1 end
print(n)
local bad = 0
for r = 1, 5 do
  local s = ""
  for l = 0, N do
    if t[s] ~= l then bad = bad + 1 end                              -- '..'
    if t[table.concat(base, "", 1, l)] ~= l then bad = bad + 1 end
    if t[string.rep("x", r) .. s] ~= nil then bad = bad + 1 end
    if t[(("y" .. s .. "y"):sub(2, -2))] ~= l then bad = bad + 1 end  -- not at the start
    s = s .. (base[l + 1] or "")
  end
end
print(bad)
-- one byte differs
local u, m = {}, 0
for l = 1, 50 do
  for p = 1, l do
    local k = ("a"):rep(p - 1) .. "\225" .. ("a"):rep(l - p)
    if u[k] then bad = bad + 1 end
    u[k] = l * 100 + p
  end
end
for l = 1, 50 do
  for p = 1, l do
    if u[("a"):rep(p - 1) .. "\225" .. ("a"):rep(l - p)] ~= l * 100 + p then bad = bad + 1 end
  end
end
for _ in pairs(u) do m = m + 1 end
print(bad, m)
-- single characters: found by a region, by C and as constants
local c, q = {}, 0
for i = 0, 255 do c[string.char(i)] = i end
local bytes = {}
for i = 0, 255 do bytes[i + 1] = string.char(i) end
bytes = table.concat(bytes)
for r = 1, 20 do
  for i = 1, #bytes do
    local x = string.sub(bytes, i, i)
    if c[x] ~= i - 1 or x ~= bytes:match("^.", i) then bad = bad + 1 end
    if x == "a" or x == "\0" or x == "\255" then q = q + 1 end
  end
end
print(bad, q)
