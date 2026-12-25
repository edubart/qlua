-- a table's layout is another one, but the fields that a loop reads are where
-- they were: they are looked up there, not in the slow way
local function sum (list)
  local s = 0
  for i = 1, #list do
    local o = list[i]
    s = s + o.x * 2
    o.x = s % 7
    s = s + o.x
  end
  return s
end
local make = {
  function (i) return {x = i, a = 1} end, function (i) return {x = i, b = 2} end,
  function (i) return {x = i, c = 3} end, function (i) return {x = i, d = 4} end,
  function (i) return {x = i + 0.5, a = 1} end, function (i) return {y = i, x = i} end,
}
for k = 1, #make do
  local list = {}
  for i = 1, 100 do list[i] = make[k](i) end
  local s
  for r = 1, 60 do s = sum(list) end
  print(k, s)
end
print(pcall(sum, {{x = 1, a = 1}, {a = 1}}))
