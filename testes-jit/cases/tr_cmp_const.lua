-- comparisons that stay in the region: numbers of both kinds with a constant,
-- also above 2^53, NaN and infinities, and booleans with booleans; other
-- operands, with metamethods and errors, leave it
-- decide: entries 109;
local vals = {0, -0.0, 1, 1.0, 1.5, -1, 7, 7.0, 6.5, 7.5, -3, -3.0, -3.5, (1 << 53) + 1, 2.0^53, math.maxinteger,
              math.mininteger, 2.0^63, -2.0^63, 1e308, 1/0, -1/0, 0/0}
local function const (t, n)
  local s = 0
  for i = 1, n do
    local v = t[i]
    if v < 7 then s = s * 3 + 1 else s = s * 3 end
    if v <= 7 then s = s * 3 + 1 else s = s * 3 end
    if v > -3 then s = s * 3 + 1 else s = s * 3 end
    if v >= -3 then s = s * 3 + 1 else s = s * 3 end
    if 1.0 > v then s = s + 2 end
    if v == 7 then s = s * 5 + 1 end
    if v ~= 1.0 then s = s * 3 + 1 end
    local a, b = v < 1, v >= 0
    s = (s * 4 + (a and 1 or 0) + (b and 2 or 0)) % 1000000007
  end
  return s
end
local function bools (t, u, n)
  local s = 0
  for i = 1, n do
    local v, x = t[i], u[i]
    if v == x then s = s + 1 end
    if v ~= x then s = s * 3 + 1 end
    if v == true then s = s + 5 end
    if v == false then s = s * 5 end
    if (v == x) == (x == v) then s = s + 1 end
    s = s % 1000000007
  end
  return s
end
local t, u = {}, {}
for i = 1, 200 do t[i] = i % 3 == 0; u[i] = i * i % 5 < 2 end
for r = 1, 60 do
  local a, b = const(vals, #vals), bools(t, u, 200)
  if r % 20 == 0 then print(a, b) end
end
for i, v in ipairs(vals) do io.write(const({v}, 1), i < #vals and " " or "\n") end
t[50] = nil; t[51] = 0; u[52] = "x"; u[53] = {}; t[54] = u[53]; u[54] = u[53]
print(bools(t, u, 200))
local M = setmetatable({}, {__lt = function (a, b) return type(a) == "table" end,
                            __le = function () return true end})
print(const({1, M, 2.5, M, 7}, 5))
for _, bad in ipairs{"5", false, {}} do
  local ok, e = pcall(const, {1, 2.5, 3, bad}, 4)
  print(ok, (e:gsub("^.-:%d+: ", "")))
end
