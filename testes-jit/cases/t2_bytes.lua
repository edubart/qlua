-- string.byte with several results, string.char with several arguments, and
-- string.sub(s, i + k, i + k) in regions
local byte, char, sub = string.byte, string.char, string.sub
local N = 600
local s = "The quick brown fox jumps over the lazy dog, 0123456789"

local function bytes (s, n, w)
  local h = 0
  for i = 1, n do
    local p = i % (#s + 6) + 1
    local a, b = byte(s, p, p + 1)
    local c, d, e, f = byte(s, p, p + 3)
    h = (h * 31 + (a or 1) + (b or 2) * 3 + (c or 3) + (d or 4) + (e or 5) * 7 + (f or 6)) % 1000003
    local x, y = byte(s, p, p + w)      -- more or fewer than wanted
    h = (h * 7 + (x or 9) + (y or 11)) % 1000003
  end
  return h
end
print(bytes(s, N, 2), bytes(s, N, 0), bytes(s, N, 5), bytes(s, N, 30), bytes(s, N, -3))
print(pcall(bytes, "", N, 1))
print(pcall(bytes, 12345, N, 1))
print(pcall(bytes, {}, N, 1))
local function byte2 (s, n, p, q)
  local h = 0
  for i = 1, n do
    local a, b, c = byte(s, p, q)
    h = (h * 31 + (a or 1) + (b or 2) * 3 + (c or 3)) % 1000003
  end
  return h
end
print(byte2(s, N, 1, 3), byte2(s, N, -3, -1), byte2(s, N, 2.0, 4), byte2(s, N, "2", 4),
      byte2(s, N, 2, "4"), byte2(s, N, 5, nil), byte2(s, N, 0, 3),
      byte2(s, N, math.mininteger, math.maxinteger), byte2(s, N, 3, 1))
print(pcall(byte2, s, N, 1.5, 3))

local function chars (n, x, y, z)
  local t = {}
  for i = 1, n do
    t[#t + 1] = char(x + i % 10, y, z)
    if i % 100 == 0 then t[#t + 1] = char(y, z) .. char(x, y, z, x, y, z, x, y, z, x, y, z, x, y, z, x, y) end
  end
  local r = table.concat(t)
  return #r, r:sub(1, 12), r:sub(-20)
end
print(chars(N, 65, 48, 33))
print(chars(N, 65, "48", 33))
print(chars(N, 65, 48.0, 33))
print(pcall(chars, N, 250, 48, 33))
print(pcall(chars, N, 65, -1, 33))
print(pcall(chars, N, 65, 48, 256))
print(pcall(chars, N, 65, 48.5, 33))
print(pcall(chars, N, 65, {}, 33))

local function letters (s, n, d)
  local t = {}
  for i = 1, n do
    local p = i % (#s + 3) + d
    t[#t + 1] = sub(s, p + 1, p + 1) .. sub(s, p - 1, p - 1)
    t[#t + 1] = sub(s, i % 2 == 0 and i or p + 1, p + 1)
  end
  local r = table.concat(t)
  return #r, r:sub(1, 30), r:sub(-30)
end
print(letters(s, N, 0))
print(letters(s, N, -4))
print(letters(s, N, 0.0))
print(pcall(letters, s, N, 0.5))
-- an '__add' that gives another number each time
local odd = load [[
  local s, n, o, sub = ...
  local h = 0
  for i = 1, n do h = (h * 3 + #sub(s, o + 1, o + 1)) % 1000003 end
  return h
]]
print(odd(s, N, 3, sub), odd(s, N, "3", sub), odd(s, N, 3.0, sub))
print(load(string.dump(odd))(s, N, setmetatable({k = 0}, {__add = function (o, x)
  o.k = o.k + 1
  return o.k % 5 + x
end}), sub))

-- a wrong argument where a number was before; none; more than fit
local function wrong (n)
  local x
  for i = 1, n do
    x = char(70, 65)
    if i == n then x = char(true, 65) end
  end
  return x
end
print(pcall(wrong, N))
local function count (n, a, b)
  local h = 0
  for i = 1, n do
    h = h + #char() + #char(a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b)
      + #char(a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b,
              a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b)
  end
  return h
end
print(count(N, 65, 66))
-- more results than there is room for before the fields of a table not created
local function room (s, n, t)
  local h = 0
  for i = 1, n do
    local o = {x = t[i % 3 + 1], y = t[i % 2 + 1], z = t[i % 5 + 1], w = t[i % 4 + 1]}
    local a, b = byte(s, 1, 20)
    h = (h * 3 + #o.x + #o.y * 5 + #o.z * 7 + #o.w * 11 + a + b) % 1000003
  end
  return h
end
print(room(s, N, {"a", "bc", "def", "ghij", "klmno"}))
