-- table.insert(t, v) and table.remove(t) without a C call (CALL__tinsert,
-- CALL__tremove, CALL__tremove0 in ljit_s_intr.c): the border is the one that
-- luaH_getn finds, with the same new hint (t1.tab.prev, t1.tab.hash); a
-- metatable (t1.tab.mt), the write barrier (t1.tab.barrier) and another function
-- with the name (t1.im.insert.id, t1.im.remove.id) take the real call
local tinsert, tremove = table.insert, table.remove

local function dump(t, n)
  local r = {}
  for i = 0, n do r[#r + 1] = tostring(rawget(t, i)) end
  return #t .. ":" .. table.concat(r, " ")
end
local function push(t, v) tinsert(t, v) end
local function pop(t) return tremove(t) end
local function pop1(t) local v = tremove(t) return v end  -- (no tail call)
local function drop(t) tremove(t) end
for i = 1, 200 do local t = {} push(t, i) push(t, i) pop(t) drop(t) end

-- up and down over several sizes, the sum of what comes out
do
  local t, s = {}, 0
  for r = 1, 40 do
    for i = 1, r do push(t, i * r) end
    for i = 1, r // 2 do s = s * 3 % 1000003 + pop(t) end
    if r % 7 == 0 then drop(t) end
    if r % 9 == 0 then print(r, s, #t, dump(t, 12)) end
  end
  while #t > 0 do s = (s + pop(t)) % 1000003 end
  print(s, #t, pop(t), pop({}), pop({[0] = "zero"}))
end

-- holes: every pattern of 8 items, then some steps; '#t' shows the hint
do
  local h = 0
  for m = 0, 255 do
    for steps = 0, 7 do
      local t = {1, 2, 3, 4, 5, 6, 7, 8}
      if m % 3 == 0 then t[9] = 9 end
      if m % 5 == 0 then t.x = 1 end
      for i = 1, 8 do if m >> (i - 1) & 1 == 0 then t[i] = nil end end
      for i = 0, 2 do
        if steps >> i & 1 == 0 then push(t, 10 + i) else h = h * 7 + ((m % 2 == 0 and pop or pop1)(t) or 77) end
        h = (h * 31 + #t) % 0xffffffffff
      end
      for i = 0, 12 do h = (h * 31 + (t[i] or 99)) % 0xffffffffff end
    end
    if m % 32 == 31 then print(m, h) end
  end
end

-- items after the array part, in the hash part
do
  local t = {1, 2, 3, 4}
  t[6] = 6; t[5] = 5
  print(pop(t), pop(t), pop(t), dump(t, 7)); push(t, "a"); push(t, "b"); print(dump(t, 7))
  t = {1, 2, 3, 4}; t[5] = 5; t[6] = 6; drop(t); print(dump(t, 7)); push(t, 7) print(dump(t, 8))
  for i = 1, 3 do
    t = {1, 2, 3, 4, [5] = 5, [6] = 6}
    print(pop1(t), pop1(t), pop1(t), dump(t, 7))
    t = {1, 2, 3, 4, [5] = 5, [6] = 6}
    drop(t); drop(t); print(dump(t, 7), pop(t), pop(t))
  end
end

-- nil and false as values
do
  local t = {1, 2, 3}
  push(t, nil) push(t, false) print(dump(t, 5), pop(t), dump(t, 5))
  tinsert(t, nil) print(dump(t, 5))
end

-- metatables
do
  local log = {}
  local mt = {__index = function (_, k) log[#log + 1] = "get" .. k end,
              __newindex = function (t, k, v) log[#log + 1] = "set" .. k rawset(t, k, v) end,
              __len = function () log[#log + 1] = "len" return 2 end}
  local t = setmetatable({1, 2, 3, 4, 5}, mt)
  t[3] = nil
  push(t, "x") print(dump(t, 6), pop(t), table.concat(log, " ")) drop(t)
  print(table.concat(log, " "))
end

-- other functions under these names, and errors
do
  local function calls(tinsert, tremove, t)
    local r = {}
    for i = 1, 100 do tinsert(t, i); r = tremove(t) end
    return r
  end
  print(calls(table.insert, table.remove, {}))
  print(calls(function (t, v) t.n = (t.n or 0) + v end, function (t) return t.n end, {}))
  local room = {1, 2, 3, 4}; room[4] = nil; room[3] = nil
  print(calls(rawequal, rawlen, room), calls(table.insert, table.unpack, {4, 5, 6}))
  print(pcall(push, 5, 1)) print(pcall(push)) print(pcall(pop, "abc")) print(pcall(drop, nil))
  print(select("#", tinsert({}, 1)), select("#", tremove({})), select("#", tremove({1})))
end

-- barrier: an old list gets new objects
for _, mode in ipairs{"incremental", "generational"} do
  collectgarbage(mode)
  local t, bad = {}, 0
  for i = 1, 64 do push(t, {i}) end
  for r = 1, 300 do
    for i = 1, 20 do pop(t) end
    collectgarbage("step", 0)
    for i = 45, 64 do push(t, {i, tostring(i) .. "x"}) end
    collectgarbage("step", 0)
    for i = 1, 50 do local _ = {{}, "y" .. i} end
    for i = 45, 64 do if t[i][1] ~= i or t[i][2] ~= i .. "x" then bad = bad + 1 end end
  end
  print(mode, bad, #t)
end
collectgarbage("generational")

-- a class with 'return table.remove(...)', and as an argument
do
  local S = {}; S.__index = S
  function S:push(v) table.insert(self.items, v) end
  function S:pop() return table.remove(self.items) end
  function S:pops() return 1, table.remove(self.items) end
  function S:twice() return (table.remove(self.items)) * 2 end
  local function sum(a, b) return a + (b or 0.25) end
  local s, n = setmetatable({items = {}}, S), 0
  for i = 1, 400 do
    s:push(i); s:push(i + 0.5); s:push(i)
    n = n + s:pop() + sum(i, table.remove(s.items))
    if i % 5 == 0 then local a, b = s:pops() n = n - a * b s:push(3) end
    if i % 7 == 0 then n = n + s:twice() end
    if i % 150 == 0 then table.remove = function(t) return #t end end
    if i % 150 == 2 then table.remove = tremove end
  end
  table.remove = tremove
  print(n, #s.items, sum(3, tremove({})), select("#", s.pop({items = {}})))
end

-- in regions, with numbers in registers around the calls
do
  local st, n, s, x = {1}, 0, 0.5, 1.5
  while #st > 0 do
    local v = tremove(st)
    n = n + 1; s = s + v * x; x = x + 0.25
    if v < 2000 then tinsert(st, 2 * v); tinsert(st, 2 * v + 1) end
  end
  print(n, s, x)
end
