-- An operator and a method of the same name are looked up in two places: the
-- metatable itself, and what its '__index' has.
local function f () return 1 end
local function g () return 1000 end
local M = {__add = f, __index = {__add = f}}
local o = setmetatable({}, M)
local function run (o, n)
  local s = 0
  for i = 1, n do s = s + (o + o) + o:__add(o) end
  return s
end
local function back (o, n)
  local s = 0
  for i = 1, n do s = s + o:__add(o) + (o + o) end
  return s
end
for i = 1, 60 do run(o, 50); back(o, 50) end
M.__index = {__add = g}; print(run(o, 50), back(o, 50))
M.__add = g; M.__index = {__add = f}; print(run(o, 50), back(o, 50))

-- table.unpack with an end asks for the length, too: the next '#' of a table
-- with holes starts there.
local function holes (u, n)
  for i = 1, n do
    u[i % 7 + 1] = 2; u[i % 7 + 2] = 3; u[i % 7 + 3] = nil; u[i % 7 + 4] = nil
    local a = table.unpack(u, 1, 1)
  end
  return #u
end
for i = 1, 60 do holes({4, 5, 6, x = 1}, 80) end
print(holes({4, 5, 6, x = 1}, 80), holes({4, 5, 6, x = 1}, 7))
