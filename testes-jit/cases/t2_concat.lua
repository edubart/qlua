-- tier 2: '..' of strings and numbers with a result of at most 240 characters
-- stays in the region, also in small functions, which are inlined.  A longer
-- result, an empty string between others, an object with '__concat' and an
-- error go to tier 1, and a loop that has them often gets a version that does
-- so at once.
-- decide: compiled 19, rejected 0;
local function key (x, y) return x .. "," .. y end
-- (more than 30 instructions: called)
local function long (x, y)
  local a, b, c = x * 2 + 1, y * 3 + 2, x + y
  a = (a + b) % 17; b = (b + c) % 19; c = (c + a) % 23
  a = (a + b) % 17; b = (b + c) % 19; c = (c + a) % 23
  return a .. ":" .. b .. ":" .. c
end
local function run (f, t, n)
  local s, x, seen = 0, 0.5, {}
  for i = 1, n do
    local k = f(t[i % #t + 1], i % 7)
    if not seen[k] then seen[k] = i; s = s + 1 end
    s = s + #k; x = x * 0.5 + i
  end
  return s, x
end
local function make () return load(string.dump(run)) end
local obj = setmetatable({}, {__concat = function (a, b)
  return (type(a) == "table" and "o" or a) .. "|" .. (type(b) == "table" and "o" or b)
end})
local r = make()
print(r(key, {1, 2.5, "a", -0.0, 1e100, "bcdefgh", 1 << 62, 0/0 ~= 0/0 and "n"}, 200))
print(r(key, {"", ("x"):rep(38), ("x"):rep(50), ("x"):rep(236), ("x"):rep(240), 3}, 100))
print(r(key, {1, obj, "a"}, 100))
print(pcall(r, key, {1, 2, true}, 100))
print(pcall(r, key, {1, 2, print and {}}, 100))
print(make()(long, {1, 2, 3, 4.5}, 200))
-- the values that the region has in registers only, over a collection
do
  local function P (x) return {x = x, s = x .. "p"} end
  local function objs (n)
    local s, l = 0, ""
    for i = 1, n do
      local p = P(i)
      l = p.x .. ";" .. #p.s
      s = s + #l + p.x
    end
    return s, l
  end
  for _ = 1, 3 do print(objs(3000)); collectgarbage() end
end
