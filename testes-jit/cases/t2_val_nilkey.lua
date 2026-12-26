-- The metatable of strings has the key "__tostring" with nil: when it gets a value later,
-- the table's layout is the same as before, and 'tostring' has to see it
local function sum (n)
  local smt = getmetatable("")
  smt.__tostring = 1; smt.__tostring = nil
  local s, x = 0, "ab"
  local f = function () return "abcdef" end
  for i = 1, n do
    s = s + #tostring(x)
    smt.__tostring = f
    s = s + #tostring(x)
    smt.__tostring = nil
  end
  return s
end
for w = 1, 5 do print(sum(200)) end
