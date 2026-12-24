-- tier 2: 'pairs' of a table without a metatable is 'next' with it, without a call; of others
-- it is called, but the loop stays.
-- decide: entries 3902; deopts 38;
local function sum (t) local n, s = 0, 0; for _, v in pairs(t) do n = n + 1; s = s + v end return n, s end
local function equal (a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not equal(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
local function run (f, n, ...) for _ = 1, n do f(...) end return f(...) end
local t = {1, 2, 3, x = 4}
print(run(sum, 300, t)); print(sum({})); print(run(sum, 5, {y = 1.5}))
local a, b = {1, {2, {z = 3}}, k = {}}, {1, {2, {z = 3}}, k = {}}
print(run(equal, 200, a, b)); b[2][2].w = 1; print(equal(a, b), equal(b, a))
-- '__pairs', and a metatable without it
local own = setmetatable({5, 6}, {__pairs = function (o)
  return function (_, i) i = (i or 0) + 1; if i < 5 then return i, 10 end end, o end})
print(pcall(sum, own)); print(pcall(sum, setmetatable({7}, {})))
print(run(sum, 300, own)); print(run(sum, 300, setmetatable({7, 8}, {}))); print(run(sum, 20, t))
-- no table
print(pcall(sum, nil)); print(pcall(sum, 1)); print((pcall(sum, "x")))
debug.setmetatable(1, {__pairs = function (n) return next, {n, n} end})
print(pcall(sum, 8)); debug.setmetatable(1, nil)
-- another function
local function with (pairs, t) local s = 0; for k in pairs(t) do s = s + k end return s end
print(run(with, 300, pairs, {4, 5, 6}), with(ipairs, {4, 5}), with(function () return next, {9} end, t))
