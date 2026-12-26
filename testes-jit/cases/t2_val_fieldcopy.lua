-- an object that is not made keeps values of any type of earlier turns: an exit at the end
-- of a turn makes it with those, not with the next turn's ('vfieldcopies')
local T = {1, "a", 2.5, false, 7, "b", {}, "c", 3, 1, "z", 0.5}
local function last (n)
  local y, x, o
  local i = 1
  while i <= n do
    if o and i > 3 and (o.v ~= T[(i - 3) % 12 + 1] or o.w ~= T[(i - 4) % 12 + 1]) then
      return i
    end
    o = {v = x, w = y}
    y = x
    x = T[(i - 1) % 12 + 1]
    i = i + 1
  end
  return "right"
end
for i = 1, 3 do print(last(60000)) end
