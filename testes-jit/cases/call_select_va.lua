-- 'select(n, ...)' with one result: the VARARG takes the argument itself
-- ('VARARG__sel'); n from both ends, out of range, of other types; other
-- functions in the place of 'select'; in regions too
local real = select
local function pick (n, ...) local v = select(n, ...) return v end
local function last (n, ...) return (select(n, ...)) end
local function sum (...)
  local s = 0
  for i = 1, select("#", ...) do s = s + select(i, ...) end
  return s
end
local function work (n, x, ...)  -- (a loop with work for registers)
  local s, k = 0.0, 1.5
  for i = 1, n do
    k = k * 1.0001 + x * 0.5 - s * 0.001
    s = s + k * (select(i % 3 + 1, ...) or 7) + select("#", ...)
    if s > 1e6 then s = s - 1e6 end
  end
  return ("%.10g"):format(s)
end
local function back (n, ...)
  local t = {}
  for i = 1, n do t[i] = select(-i, ...) end
  return table.concat(t, " ")
end
for r = 1, 40 do pick(1, 2); last(1, 2); sum(1, 2); back(1, 2) end
for r = 1, 3 do
  print(pick(1), pick(1, "a"), pick(2, "a"), pick(2, "a", nil, 3), pick(3, "a", nil, 3))
  print(pick(-1, "a", "b"), pick(-2, "a", "b"), pcall(pick, -3, "a", "b"))
  print(pcall(pick, 0, "a"), pcall(pick, -1), pick(math.maxinteger, 1))
  print(pcall(pick, math.mininteger, 1, 2))
  print(pick("#"), pick("#", nil), pick("#", 1, nil, nil), pick("#x", 1, 2))
  print(pick(2.0, "a", "b"), pick("2", "a", "b"), pcall(pick, 1.5, 1), pcall(pick, "x", 1))
  print(pcall(pick, nil, 1), pcall(pick, {}, 1), pcall(pick, ("#"):rep(50), 1, 2))
  print(last(2, 1, 2, 3), sum(), sum(1), sum(1, 2.5, 3), sum(1, 2, 3, 4, 5, 6, 7, 8))
  print(work(2000, 0.5, 1, 2, 3), work(2000, 0.5, 1, 2.5), work(500, 1))
  print(back(3, "a", "b", "c", "d"))
end
print(pcall(sum, 1, {}, 2)); print(pcall(sum, 1, nil)); print(sum(table.unpack({}, 1, 0)))
do  -- many arguments; collectable ones
  local t = {}; for i = 1, 180 do t[i] = "s" .. i end
  print(pick(180, table.unpack(t)), pick(-180, table.unpack(t)), pick(181, table.unpack(t)), pick("#", table.unpack(t)))
  local big = {}; for i = 1, 5000 do big[i] = i end
  print(sum(table.unpack(big)), pick(-1, table.unpack(big)))
end
do  -- the result goes to a local that is an argument, and to a call
  local function f (a, ...) a = select(a, ...); return a, (select("#", ...)) end
  for i = 1, 60 do f(1, i) end
  print(f(2, 7, 8), math.max((select(2, 1, 5, 3)), 4))
end
-- another 'select'
local function hot () local s = 0 for i = 1, 60 do s = s + (pick(i % 3 + 1, 1, 2, 3)) end return s end
print(hot())
select = function (n, ...) return n * 10, ... end
print(pick(1, 5), last(2, 5), hot(), pcall(sum, 1, 2))
select = math.max; print(pick(1, 5), hot()); select = nil; print(pcall(pick, 1, 2)); select = real
print(pick(1, 5), hot())
-- hooks, a coroutine
local c = 0
debug.sethook(function () c = c + 1 end, "c"); print(pick(2, 5, 6), sum(1, 2)); debug.sethook(); print(c)
print(coroutine.wrap(function (...) coroutine.yield(); return select(2, ...), sum(...) end)(1, 2, 3))
local co = coroutine.wrap(function (...) for i = 1, 100 do coroutine.yield((select(i % 2 + 1, ...))) end end)
local s = 0; for i = 1, 100 do s = s + co(3, 4) end; print(s)
