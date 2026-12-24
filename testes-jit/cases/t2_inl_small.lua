-- regions: a function called by an inlined one is inlined if it is small, or
-- if the call is in a 'for' loop.  Of these functions 'once' is not a region
-- with 'mid' inlined, 'few' and 'loop' are.
-- decide: inlined: compiled 3, entries 298
local function big (a, b)
  local c, d = a * 2, b * 3
  return (c - d) * (c + d) - (a + (b + (c + d)))
end
local function small (a) return a + 1 end
local function mid (x) return big(x, 1) + 1 end
local function mid2 (x) return small(x) + 1 end
local function once (x) return mid(x + 1) * 2 end
local function few (x) return mid2(x + 1) * 2 end
local function loop (n)
  local s = 0
  for i = 1, n do s = s + mid(i) end
  return s
end
for i = 1, 100 do
  local a, b, c = once(i), few(i), loop(i)
  if i % 20 == 0 then print(a, b, c) end
end
