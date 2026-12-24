-- decide: entries 410; deopts 1;
-- '<' and '<=' of strings stay in the region; other operands leave it
local long = string.rep("x", 50)
local W = {"b", "a\0c", "a", "a\0", "", "abcdefghi", "abcdefghj", "abcdefgh",
           "\xe9", "B", long, long .. "a", long .. "\0", "abcdefghi\0"}
local function count (W, n)
  local lt, le, no, f = 0, 0, 0, 0.5
  for i = 0, n - 1 do
    local a, b = W[i % #W + 1], W[i // #W % #W + 1]
    f = f + i                       -- (a float and integers in registers)
    if a < b then lt = lt + i end
    if a <= b then le = le + 1 end
    if not (a < b) then no = no + f end
  end
  return lt, le, no, f
end
print(count(W, 1960))
print(count(W, 1960))
print(count({3, 4.5, 1}, 90))

local mt = {__lt = function (a, b) return #tostring(a) % 2 == 0 end,
            __le = function (a, b) return true end}
local T = setmetatable({}, mt)
local function mixed (a, b, n)
  local s = 0
  for i = 1, n do if a < b then s = s + 1 end if a <= b then s = s + 2 end end
  return s
end
print(mixed("a", "b", 100), mixed("b", "a", 100), mixed("a", "a", 100))
print(mixed("aa", T, 100), mixed("aaa", T, 100))
print(pcall(mixed, "a", 1, 100))
print(pcall(mixed, 1, "a", 100))
print(pcall(mixed, 1.5, "a", 100))
print(mixed("a", "b", 100))
