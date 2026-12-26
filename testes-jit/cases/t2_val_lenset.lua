-- the length of a table made in a loop, before and after a 'setmetatable' of it: '__len' counts
-- for the second one (t2.val.lenmt)
local N = {__len = function () return 4 end}
local function always (n)
  local s = 0
  for i = 1, n do
    local t = {i}
    s = s + #t
    setmetatable(t, N)
    s = s + #t * 10
  end
  return s
end
local function sometimes (n, list)
  local s = 0
  for i = 1, n do
    local t = list[i]
    s = s + #t
    if i > 50 then setmetatable(t, N) end
    s = s + #t * 10
  end
  return s
end
for _ = 1, 6 do
  local list = {}
  for i = 1, 100 do list[i] = {i} end
  print(always(100), sometimes(100, list))
end

-- in an inner loop, whose length would else be taken once before it
local function inner (n)
  local s = 0
  for i = 1, n do
    local t = {i}
    for j = 1, 6 do
      s = s + #t
      if j == 4 then setmetatable(t, N) end
    end
  end
  return s
end
for _ = 1, 6 do print(inner(50)) end
