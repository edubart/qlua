-- '#' of a table that a loop makes: it leaves a hint in the table, which decides about
-- the border found later, when the table has a hole
local kept
local function pair (n)
  local s = 0
  for i = 1, n do
    local o = {1.5, i}
    s = s + #o; kept = o
  end
  return s
end
local function hole (n)
  local s, o = 0, {1.5, 2}
  for i = 1, n do s = s + #o; o[1] = nil end
  return s
end
local function none (n)
  local s = 0
  for i = 1, n do
    local o = {x = i}
    s = s + #o + o.x
  end
  return s
end
for t = 1, 9 do
  print(pair(t * 9)); kept[1] = nil
  print(#kept, hole(t * 7), none(t * 9))
end
