-- a variable that gets its table from constructors of different sizes: the
-- order of 'next' (and '#t') is that of the last one
local function keys(t)
  local r = {}
  for k, v in next, t do r[#r + 1] = tostring(k) .. "=" .. tostring(v) end
  return table.concat(r, " ") .. " #" .. #t
end
local function hash(n)
  local acc, s = {x = 0, y = 0}, 0
  for r = 1, 3 do
    for i = 1, n do
      if i % 3 == 0 then acc = {x = acc.x + 1, y = i}
      else acc = {x = acc.y, x = acc.x + 2, y = i, y = i + 1, y = 3} end
      s = s + acc.x + acc.y
    end
    print(s, keys(acc))
  end
end
local function array(n)
  local acc, s = {0, 0}, 0
  for r = 1, 3 do
    for i = 1, n do
      if i % 3 == 0 then acc = {[2] = i, [1] = acc[1] + 1}
      else acc = {[2] = i, [1] = acc[2], [2] = i, [1] = 7, [2] = i + 1} end
      s = s + acc[1] + acc[2]
    end
    print(s, keys(acc))
    acc[2] = nil; print(keys(acc)); acc[2] = 1
  end
end
for r = 1, 3 do for n = 200, 202 do hash(n); array(n) end end
