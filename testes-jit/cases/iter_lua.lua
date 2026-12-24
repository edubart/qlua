-- TFORCALL of an iterator that is a Lua function, without C (ljit_r_mm.c):
-- numbers of results, iterators with fixed, variable and too few parameters,
-- tail calls, yields, errors, deep nesting ("C stack overflow" as in stock),
-- hooks set and seen in the iterator, changes of the iterator.
local function P (...) print(select("#", ...), ...) end
local function upto (s, i) i = i + 1 if i <= s then return i, i * 2, i * 3 end end
local function va (...) local s, i = ... if i < s then return i + 1, ... end end
local function none (s) end
local function tail (s, i) return upto(s, i) end
local function vals (t) local i = 0 return function () i = i + 1 return t[i] end end
for rep = 1, 3 do
  for i in upto, 3, 0 do P(i) end
  for i, a in upto, 3, 0 do P(i, a) end
  for i, a, b, c, d in upto, 3, 0 do P(i, a, b, c, d) end
  for i, a, b, c, d in va, 3, 0 do P(i, a, b, c, d) end
  for i in none, 3, 0 do P("never") end
  for i, a in tail, 4, 1 do P(i, a) end
  for v in vals{5, "x", false, 7} do P(v) end   -- (false goes on)
  for i, a in setmetatable({}, {__call = function (_, s, i) return upto(s, i) end}), 2, 0 do
    P(i, a)
  end
  for i in upto, 9, 0 do if i == 4 then break end for j in upto, i, 0 do P(i, j) end end
end
-- many turns, in a function
local function sum (n) local s = 0 for i, a in upto, n, 0 do s = s + a end return s end
for i = 1, 5 do print(sum(i * 100)) end
-- the iterator changes, also to one of C
local kinds = {upto, va, tail, next}
for r = 1, 40 do
  local f = kinds[r % 4 + 1]
  local n = 0
  if f == next then for k, v in f, {1, 2, 3}, nil do n = n + v end
  else for k, v in f, 5, 0 do n = n + k end end
  assert(n == (f == next and 6 or 15))
end
-- the loop's variables are no longer what the iterator left
local function clobber (s, i) local a, b, c, d, e = 1, 2, 3, 4, 5
  if i < s then return i + 1 end end
for i, a, b in clobber, 3, 0 do P(i, a, b) end
-- parameters that the loop gives no argument for
local function more (s, i, a, b, c, d)
  local r = tostring(a) .. tostring(b) .. tostring(c) .. tostring(d)
  a, b, c, d = i, i, i, i
  if i < s then return i + 1, r, a, b, c, d end
end
for r = 1, 3 do for i, a, b, c, d, e in more, 3, 0 do P(i, a, b, c, d, e) end end
-- a value to close
do
  local c = setmetatable({}, {__close = function (_, e) print("close", e) end})
  for i in upto, 3, 0, c do if i == 2 then break end end
  print(pcall(function () for i in upto, 3, 0, c do error("e" .. i) end end))
end
-- yields in the iterator and in what it calls
local yield = coroutine.yield
local function yielding (s, i) if i < s then yield("y" .. i) return i + 1, yield("z") end end
for r = 1, 3 do
  local co = coroutine.wrap(function (n)
    local s = ""
    for i, a in yielding, n, 0 do s = s .. i .. tostring(a) .. "," end
    for i in vals{1, 2} do s = s .. i end
    return s
  end)
  local x = co(3)
  while #x == 2 or x == "z" do io.write(x, " ") x = co(#x) end
  print(x)
end
-- errors: message, traceback, and what a pcall in a coroutine catches after
-- a yield
local function bad (s, i) if i == s then local x = nil + i end return i + 1 end
for i = 1, 3 do print(pcall(function () for i in bad, 4, 0 do end end)) end
print((xpcall(function () for i in bad, 4, 0 do end end, function (m)
  print((debug.traceback(m, 1):gsub("%[C%]: in %?", ""))) end)))
print(coroutine.wrap(function ()
  local ok, m = pcall(function ()
    for i in function (s, i) yield(i) return bad(s, i) end, 3, 0 do end
  end)
  for i in upto, 2, 0 do yield(m) end
  return "end"
end)())
do
  local co = coroutine.wrap(function ()
    print(pcall(function ()
      for i in function (s, i) yield(i) return bad(s, i) end, 3, 0 do end
    end))
    for i in upto, 2, 0 do yield(-i) end
    return "end"
  end)
  for i = 1, 7 do io.write(tostring(co()), " ") end print()
end
-- a for in the iterator of a for in ...
local depth = 0
local function deep (s, i)
  if i then return nil end
  depth = depth + 1
  for _ in deep, s, nil do end
  return 1
end
local function run () for _ in deep, 1, nil do end end
for i = 1, 3 do
  depth = 0
  local ok, m = pcall(run)
  print(ok, depth, (tostring(m):gsub("^.-:%d+: ", "")))
end
-- hooks: set by the iterator, count and line events in it and after it
local log
local function hooked (s, i)
  i = i + 1
  if i == 2 then debug.sethook(function (e, l) log[#log + 1] = e .. tostring(l) end, "crl", 3)
  elseif i == 4 then debug.sethook() end
  if i <= s then return i end
end
local function loop ()
  local s = 0
  for i in hooked, 5, 0 do
    s = s + i
  end
  return s
end
for r = 1, 3 do log = {}; print(loop(), #log, table.concat(log, " ")) end
print(debug.getinfo(1, "l").currentline)
