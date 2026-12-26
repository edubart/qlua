-- a store of a metatable is no check of the size of the array (offset 32 of both)
local mt = {x = 1}
local hold = {x = {}}
local k = table.create(8000)
local function make(i) return {i, i, i} end
for i = 1, 8000 do k[i] = make(i) end
local function f(i)
  local t = {i, i, i}
  hold.x = t
  setmetatable(t, mt)
  return t[33]
end
local n = 0
for r = 1, 10 do
  for i = r, 8000, 10 do k[i] = make(i) end   -- frees some, among others that live
  if r % 5 == 0 then collectgarbage() end
  for i = 1, 100 do if f(i) ~= nil then n = n + 1 end end
end
print("t[33] of {i,i,i} was not nil:", n)

do
-- the same with a store: t[33] = v goes behind the array
local mt = {x = 1}
local hold = {x = {}}
local k = table.create(8000)
local function make(i) return {i, i, i} end
for i = 1, 8000 do k[i] = make(i) end
local function f(i)
  local t = {i, i, i}
  hold.x = t
  setmetatable(t, mt)
  t[33] = 7
  return t
end
local n = 0
for r = 1, 10 do
  for i = r, 8000, 10 do k[i] = make(i) end
  if r % 5 == 0 then collectgarbage() end
  for i = 1, 100 do if rawget(f(i), 33) ~= 7 or next(f(i), 3) ~= 33 then n = n + 1 end end
end
print("t[33] = 7 was lost:", n)

end
