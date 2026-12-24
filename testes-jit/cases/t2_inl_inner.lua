-- decide: entries 1968; deopts 0;
-- a loop with more calls than can be inlined: those of the loop inside come
-- first (point t2.inl.inner: else they are real calls, which enter regions)
local function add(x) return x + 1 end
local function twice(x) return add(x) + add(x + 1) end
local function run(n)
  local s = 0
  for i = 1, n do
    s = (s + twice(i + 0)) % 1000003
    s = (s + twice(i + 1)) % 1000003
    s = (s + twice(i + 2)) % 1000003
    s = (s + twice(i + 3)) % 1000003
    s = (s + twice(i + 4)) % 1000003
    s = (s + twice(i + 5)) % 1000003
    s = (s + twice(i + 6)) % 1000003
    s = (s + twice(i + 7)) % 1000003
    s = (s + twice(i + 8)) % 1000003
    s = (s + twice(i + 9)) % 1000003
    s = (s + twice(i + 10)) % 1000003
    s = (s + twice(i + 11)) % 1000003
    s = (s + twice(i + 12)) % 1000003
    s = (s + twice(i + 13)) % 1000003
    s = (s + twice(i + 14)) % 1000003
    s = (s + twice(i + 15)) % 1000003
    s = (s + twice(i + 16)) % 1000003
    s = (s + twice(i + 17)) % 1000003
    s = (s + twice(i + 18)) % 1000003
    s = (s + twice(i + 19)) % 1000003
    s = (s + twice(i + 20)) % 1000003
    s = (s + twice(i + 21)) % 1000003
    s = (s + twice(i + 22)) % 1000003
    s = (s + twice(i + 23)) % 1000003
    for j = 1, 30 do s = (s + twice(j) + twice(s)) % 1000003 end
  end
  return s
end
for r = 1, 3 do print(run(50)) end
