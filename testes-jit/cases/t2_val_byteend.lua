-- string.byte behind the end of a string (vbyteopt): nil where one result is asked for,
-- none where all are; with one or several results, indices from both ends.
local function digest(text, h)
    h = h or 5381
    for i = 1, #text, 4 do
        local a, b, c, d = text:byte(i, i + 3)
        h = (h * 33 + a + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216) % 4294967291
    end
    return h
end
local function count(s)
  local i, n = 1, 0
  while true do
    local c = s:byte(i)
    if not c then return n, i end
    n = n + c; i = i + 1
  end
end
local function last(s, k) return s:byte(k) end
local t = {}
for i = 1, 300 do t[i] = ("abcdefghijklmnopqrst\255\0xyz"):sub(1, i % 25):rep(1 + i % 3) end
local x, y, z, w = 0, 0, 0, 0
for r = 1, 4 do for i = 1, 300 do
  x = x + digest(t[i]); local n, j = count(t[i]); y = y + n; z = z + j
  w = w + (last(t[i], -1 - i % 7) or 1000) + (last(t[i], i % 9) or 2000)
end end
print(x, y, z, w)
local function all(s, k) return s:byte(k) end
local n, m = 0, 0
for i = 1, 3000 do
  n = n + select("#", all("abc", i % 5)); m = m + select("#", ("abc"):byte(i % 5 + 1))
  local t = {("xyz"):byte(i % 4 + 1)}; n = n + #t
end
print(n, m)
