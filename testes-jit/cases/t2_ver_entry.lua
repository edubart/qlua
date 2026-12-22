-- tier 2: a check that fails in mid-loop goes on in the version made for
-- it, where it failed (point t2.ver.entry: else in tier 1 until the loop's
-- next turn), and later failures of it go there directly.  The loops leave
-- values that only registers had: all must be in the version that goes on.
-- decide: entries 922; deopts 325;
local function f(a, n)
  local s, m, c = 0, 0, 0
  for i = 1, n do
    local v = a[i]
    c = c + 1
    local w = v * 3 + c
    s = s + w
    if w > m then m = w end
  end
  return s, m, c
end
local a = {}
for i = 1, 90 do a[i] = i % 3 == 0 and i + 0.25 or i end
for r = 1, 10 do print(f(a, 90)) end
-- the type of a slot that lives across iterations, an upvalue, and a call
local up = 1
local function g(x) return x * 2 end
local function h(n, k)
  local t = 1
  for i = 1, n do
    if i == k then t = t + 0.5; up = up + 0.5 end
    if i == k + 9 then up = 3 end
    t = t + up
    t = t + g(t) % 5
  end
  return t
end
for r = 1, 10 do print(h(40, r * 4)) end
-- error in a version entered in mid-loop: line and values as ever
local function e(a, n)
  local s = 0
  for i = 1, n do
    s = s + a[i]
  end
  return s
end
for r = 1, 6 do
  a[50] = nil
  print(pcall(e, a, 49 + r % 2))
  a[50] = 50.5
end
