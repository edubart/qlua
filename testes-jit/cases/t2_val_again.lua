-- a field that is an integer or a float by turns, before a loop that is built again
do
local function f(p, q, w, m, n, a, s)
  for i = 1, n do
    a[#a + 1] = s
    p.x = w[i]
    for j = 1, 3 do p.x = i + 0.5 end
    q.x = m[i]
  end
end
local function go(kind, r)
  local w, m = {}, {}
  for i = 1, 100 do
    w[i] = kind == 1 and i or kind == 2 and i * 0.5 or i % 3 == 0 and i or i * 0.5
    m[i] = kind == 3 and i > 80 and tostring(i) or i
  end
  local function new() return {x = kind == 2 and 1.5 or 1, y = 2} end
  local o, p, q = new(), r % 4 == 1 and {y = 1, x = 2} or new(), new()
  if r % 4 == 0 then q = p end
  f(p, q, w, m, 99, {}, 0)
  if tostring(q.x) ~= "99" then print("wrong", kind, r, q.x) end
end
local ks = {4,2,1,1,3,2}
for r = 1, 60 do go(ks[(r - 1) // 10 + 1], r) end

end

-- a variable gets another between string.find and the test of its result, after an
-- instruction as in tier 1
do
local function f(src, cur, n)
  local s, prev, last = 0, "wrong", 0
  for i = 1, n do
    last = select("#", i, last)
    s = src:find("b", i, true)
    prev = cur
    if s then s = i end
  end
  return prev
end
local bad = 0
for r = 1, 1500 do if f("ab", r, 100) ~= r then bad = bad + 1 end end
print("wrong results", bad)
end
