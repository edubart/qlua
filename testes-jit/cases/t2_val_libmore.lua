-- library calls of the value compiler: string.match in a tail call, string.byte with all
-- of its results passed on, '%d' of floats, math.type of a number of either type
local function last(s) return s:match("%S+$") end
local function pair(s) return s:match("(%a)(%d)") end  -- (how many results is not known)
local function digit(s) return s:match("%a(%d)") end
local function count(...) return select("#", ...) end
local n, out = 0, {}
for i = 1, 300 do
  n = n + #(last("ab c" .. i % 50) or "") + count(last("a ")) + count(pair("--a1"))
  n = n + count(pair("--")) + (digit(i % 9 == 0 and "a" or "b" .. i % 10) or 100)
end
print(n)

local function join(a, b, c, d, e) return a | b << 8 | c << 16 | (d or 7) << 24, e end
local function word(s, i) return (join(s:byte(i, i + 3))) end
local z = 0
for i = 1, 300 do z = z * 5 ~ word("abcdefghij", i % 7 + 1) end
print(z, word("abc", 1), pcall(word, "abc", 3))

local fm, mt = string.format, math.type
local function show(v) return fm("%d %4d %x", v, v, v) end
local function int(v) return mt(v) == "integer" end
local ints = 0
for i = 1, 300 do
  local v = i % 3 == 0 and i / 3 or i  -- (a float that is an integer)
  out[i % 40 + 1] = show(v)
  if int(v) then ints = ints + 1 end
  if mt(v) == "float" then ints = ints + 1000 end
  ints = ints + 2.0 ^ 3
end
print(ints, table.concat(out, ","), show(-5.0))
print(pcall(show, 1.5))

-- string.find from an index that is an integer or a float by turns; gsub with such a number
local function either (s, x, n)
  local r, u = 0
  for i = 1, n do
    r = r + (string.find(s, "b", x, true) or 0)
    u = string.gsub(s, "a", x)
    x = (i % 2 == 0) and 1 or 2.0
  end
  return r, u
end
print(either("abcabc", 1, 200)); print(either("abcabc", 1, 201))
