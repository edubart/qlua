-- a call of the running function that makes tables real first
local function h (d)
  return d > 0 and {l = h(d - 1), r = d % 3 > 0 and h(d - 2), v = d}
end
local function sum (t)
  return t and t.v + sum(t.l) + sum(t.r) or 0
end
local s = 0
for i = 1, 60 do s = s + sum(h(i % 11)) end
print(s)
