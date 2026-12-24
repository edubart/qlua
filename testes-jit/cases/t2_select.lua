-- 'select' with a known number of arguments, also from the '...' of an inlined
-- function, and 'string.sub' in regions: what is in registers stays there
-- decide: entries 13; deopts 1;
local select, tostring = select, tostring
local function second (...) return (select(2, ...)) end
local function last (...) return (select(-1, ...)) end
local function at (i, ...) local v = select(i, ...) return v end
local function count (...) local n = select("#", ...) return n end
local function sum (...)
  local s = 0.5
  for i = 1, select("#", ...) do local v = select(i, ...) s = s + v end
  return s
end

local function plain (n, t, f)
  local s, x, c = 0, 1.5, 0
  for i = 1, n do
    s = s + select(2, i, 7) + select(-1, i, x, 3) + select("#", i, x) + t[i % 3 + 1]
    x = x * 0.5 + second(i, x, 2) + last(1, 2, i)
    c = c + count() + count(nil) + count(1, nil, nil) + #t
    if at(3, i, f) == nil and at(2, i, f) == f then c = c + 1 end
    s = s + select(1, t, i)[1] + sum(i, 2, 3) + sum(i)
  end
  return s, x, c
end
for i = 1, 4 do print(plain(3000 + i, {i, 2, 3}, {})) end

local function subs (n, str, t)
  local k, x = 0, 0.25
  for i = 1, n do
    local j = i % 9 - 3
    k = k + #str:sub(j) + #str:sub(j, 6) * 3 + #str:sub(2, j) * 5 + t[i % 2 + 1]
    if str:sub(-3) == "rld" then x = x * 0.75 + i end
    if str:sub(j, j + 1) == "lo" then k = k + 100 end
  end
  return k, x
end
for i = 1, 4 do print(subs(3000 + i, "hello world", {i, 3})) end
print(subs(3000, "hello wide world, longer than the forty letters of short strings", {1, 3}))
