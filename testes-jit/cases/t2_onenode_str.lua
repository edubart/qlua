-- decide: deopts 2;
-- string methods found through tables with a hash part of one node: the string
-- metatable has '__index' only, and that table one function; both change later
local byte = string.byte
local mt = getmetatable("")
local old = mt.__index
local function run (s, n, at, change)
  local r = 0
  for i = 1, n do
    r = r + s:byte(i % 5 + 1)
    if i == at then change() end
  end
  return r
end
local function try (name, change)
  mt.__index = {byte = byte}
  print(name, run("hello", 500), pcall(run, "hello", 500, 250, change))
  mt.__index = {byte = byte}
end
for k in pairs(mt) do if k ~= "__index" then mt[k] = nil end end
mt.__index = {byte = byte}
print(run("hello", 2000), run("world", 2000))
debug.setmetatable("", {__index = {byte = byte}})   -- (really one node each)
mt = getmetatable("")
print(run("hello", 2000), run("world", 2000))
do
  local s, r = "hello", 0
  for i = 1, 2000 do r = r + s:byte(i % 5 + 1) end
  print(r)
end
try("function", function () mt.__index.byte = function (_, i) return i end end)
try("table", function () mt.__index = {byte = function () return 1 end} end)
try("other key", function () mt.__index = {Byte = byte} end)
try("larger", function () mt.__index = {byte = byte, len = string.len, x = 1} end)
try("absent", function () mt.__index = nil end)
mt.__index = old
