-- A new table with a field that is an integer on one way and a float on the other
-- (t2.val.mixfresh): the field is read, and written, right after that.
local function read (keep, n)
  local s = 0.0
  for i = 1, n do
    local y = 0.5
    if i % 3 == 0 then y = i end
    local t = {x = i, y = y}
    keep.o = t
    s = s + t.y
  end
  return s
end

local function write (keep, n)
  local s = 0.0
  for i = 1, n do
    local y = 0.5
    if i % 3 == 0 then y = i end
    local t = {x = i, y = y}
    keep.o = t
    t.y = s + 0.25
    s = s + keep.o.y % 7
  end
  return s, keep.o.y
end

for i = 1, 6 do
  print(i, read({}, 20 + i), write({}, 20 + i))
end
