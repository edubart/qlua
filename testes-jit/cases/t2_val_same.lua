-- equality of two values that both may have any type: '__eq', long strings, and
-- integers that a float cannot hold leave it to Lua (t2.val.same, t2.val.samebig)
local M = {__eq = function (a, b) return a.n == b.n end}
local function T (n) return setmetatable({n = n}, M) end
local function count (list, other)
  local n, m = 0, 0
  for k, v in pairs(list) do
    if v == other[k] then n = n + 1 else m = m + k end
  end
  return n, m
end
local long = ("x"):rep(50)
local a = {1, 2.5, "a", true, false, T(1), T(2), long .. "1", long .. "2", print, 3, 2^53, 7}
local b = {1, 2.5, "a", true, true, T(1), T(3), long .. "1", long .. "3", print, 3.0, 2^53 | 0, "7"}
for i = 1, 30 do print(count(a, b)) end
local function big (list, other)
  local n, m = 0, 0
  for k, v in pairs(list) do
    if v == other[k] then n = n + 1 else m = m + k end
  end
  return n, m
end
local c = {2^53, "k", 2^60, -2^63, 1.5, true}
local d = {(2^53 | 0) + 1, "k", 1 << 60, math.mininteger, 1, 1}
for i = 1, 30 do print(big(c, d)) end
print(count({T(1), 1, "x"}, {T(1), 1, "x"}), count({long .. "4", 1, {}}, {long .. "4", 1, {}}))
