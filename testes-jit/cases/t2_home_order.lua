-- a variable that gets its table from constructors of different sizes: the
-- order of 'next' (which the hash seed changes) is that of the last one
local function keys (t)
  local r = {}
  for k in next, t do r[#r + 1] = tostring(k) end
  return table.concat(r, " ")
end
local one = "local a, i = ... return {x = a.x + 1, y = i}"
local two = "local a, i = ... return {x = a.y, x = a.x + 2, y = i, y = i + 1, y = 3}"
local function hash (n)
  local acc, s, old = {x = 0, y = 0}, 0
  for r = 1, 3 do
    for i = 1, n do
      if i == n then old = {x = acc.x, y = acc.y} end
      if i % 3 == 0 then acc = {x = acc.x + 1, y = i}
      else acc = {x = acc.y, x = acc.x + 2, y = i, y = i + 1, y = 3} end
      s = s + acc.x + acc.y
    end
    local want = load(n % 3 == 0 and one or two)(old, n)  -- (never compiled)
    print(s, acc.x, acc.y, keys(acc) == keys(want))
  end
end
local function hash1 (n)
  local acc, s = {x = 0, y = 0}, 0
  for i = 1, n do
    if i % 3 == 0 then acc = {x = acc.x + 1, y = i}
    else acc = {x = acc.y, x = acc.x + 2, y = i, y = i + 1, y = 3} end
    s = s + acc.x + acc.y
  end
  local want = load(n % 3 == 0 and one or two)({x = 0, y = 0}, n)
  print(s, acc.x, acc.y, keys(acc) == keys(want))
end
local function array (n)
  local acc, s = {0, 0}, 0
  for i = 1, n do
    if i % 3 == 0 then acc = {[2] = i, [1] = acc[1] + 1}
    else acc = {[2] = i, [1] = acc[2], [2] = i, [1] = 7, [2] = i + 1} end
    s = s + acc[1] + acc[2]
  end
  print(s, keys(acc), #acc)
  acc[2] = nil; print(keys(acc), #acc)
end
for r = 1, 3 do for n = 200, 202 do hash(n); hash1(n); array(n) end end
