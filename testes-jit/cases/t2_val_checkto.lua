-- What one of two called functions checks, where the other one always fails, is checked again
-- for the caller: its division, or its read of a string, goes before the loop, over the call
local function A(o, d) return 7 // d end
local function B(o, d) error("b", 0) end
local a, b = {f = A}, {f = B}
local function run(t, x, d, n)
  local s = 0
  for i = 1, n do
    local o = t[i]
    s = s + o:f(d)
    s = s + x // d + x % d
  end
  return s
end
local ta, tb = {}, {}
for i = 1, 100 do ta[i] = a; tb[i] = i == 50 and b or a end
local tc = {b, a, a}
local n = 0
for r = 1, 400 do
  run(ta, 100 + r, 3, 100)
  if not pcall(run, tb, 100 + r, 3, 100) then n = n + 1 end
  if not pcall(run, tc, 100 + r, 3, 3) then n = n + 1 end
end
print(n, run(ta, 50, 3, 100))
print(pcall(run, tc, 50, 0, 3))
print(pcall(run, ta, 50, 0, 3))
print(pcall(run, ta, 50, -1, 100))
local s = "hello"
local function C(o, i) return s:byte(i) or 0 end
a.f = C
local function bytes(t, i, n)
  local c = 0
  for k = 1, n do
    c = c + t[k]:f(i)
    c = c + (s:byte(i) or 0)
  end
  return c
end
n = 0
for r = 1, 400 do
  bytes(ta, r % 9 + 1, 100)
  if not pcall(bytes, tb, r % 9 + 1, 100) then n = n + 1 end
  if not pcall(bytes, tc, r % 9 + 1, 3) then n = n + 1 end
end
print(n, bytes(ta, 3, 100), bytes(ta, 9, 100))
print(pcall(bytes, tc, -(1 << 40), 3))
print(pcall(bytes, ta, -(1 << 40), 100))
