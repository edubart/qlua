-- 'pairs' over tables with a metatable: without '__pairs', with one that comes later, and
-- mixed with tables that have none; '__index' and '__len' play no role there.
local Class = {} Class.__index = Class; Class.other = 100
local Two = setmetatable({}, {__index = function(_, k) error(k) end})
local function sum (t)
  local s, n = 0.0, 0
  for k, v in pairs(t) do s = s + v; n = n + (k == "x" and 10 or 1) end
  return s, n
end
local function keys (t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end
local function run (name, make)
  local f = load("local sum, make = ... local s, n = 0.0, 0 for i = 1, 60 do " ..
                 "local a, b = sum(make(i)) s = s * 0.5 + a; n = n + b end return s, n")
  print(name, f(sum, make))
end
local function object (i, mt) return setmetatable({x = i, y = i + 0.5, [i % 3 == 0 and "z" or "w"] = 1}, mt) end
run("objects", function(i) return object(i, Class) end)
run("lists", function(i) return setmetatable({i, i + 1, i + 0.5}, Class) end)
run("two classes", function(i) return object(i, i % 5 == 0 and Two or Class) end)
run("some without", function(i) return object(i, i % 4 ~= 0 and Class or nil) end)
run("later with", function(i) return object(i, i > 40 and Class or nil) end)
run("empty", function(i) return setmetatable({x = i > 30 and i or nil}, Class) end)
local function one (_, k) if k == nil then return "x", 1000 end end
run("another __pairs", function(i)
  return object(i, i == 45 and {__pairs = function(t) return one, t, nil end} or Class) end)
run("a new __pairs", function(i)
  if i == 50 then Class.__pairs = function(t) return one, t, nil end end
  if i == 55 then Class.__pairs = nil end
  return object(i, Class) end)
Class.__pairs = function(t) return one, t, nil end
run("__pairs", function(i) return object(i, Class) end)
Class.__pairs = nil
for i = 1, 40 do
  if i == 30 then Class.__pairs = false end
  local ok, e = pcall(keys, object(i, Class))
  io.write(i < 30 and e or (e:gsub("^.-:%d+: ", "")), " ")
end
print()
