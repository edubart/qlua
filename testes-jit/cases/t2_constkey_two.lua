-- A known key and tables of two layouts by turns: after the first failure the
-- item is looked up, and its type stays known (not a version for each).
-- decide: compiled 8, rejected 0; entries 10; deopts 5;
local function get (o, k) return o[k] end
local A, B = {a = 1}, {x1 = 1, x2 = 2, x3 = 3, a = 1}
local function run (n)
  local s = 0
  for i = 1, n do
    local o = i % 2 == 0 and A or B
    s = s + get(o, "a")
  end
  return s
end
for r = 1, 40 do run(200) end
print(run(1000))
