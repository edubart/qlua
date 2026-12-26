-- several results that may be nil, each with a value in its place: once they are nil,
-- a new version of the loop is made (with the new compiler alone, too)
-- decide: deopts 3;
local function g(s, i, n)
  local r = 0
  for k = 1, n do
    local a, b, c = s:byte(i, i + 2)
    r = r + (a or 1000) + (b or 2000) + (c or 3000)
  end
  return r
end
local s = 0
for k = 1, 300 do s = s + g("abcdef", k % 9 + 1, 8) end
for k = 1, 2000 do s = s + g("abcdef", 50, 100) end
print(s)
