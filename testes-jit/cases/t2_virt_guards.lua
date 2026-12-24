-- tier 2, virtual tables and operators ('t2_virt'): guards that only a class or a table of the same size, but with other keys,
-- gets past: in tables of one node each key is in the same place
collectgarbage("incremental")  -- (its pace decides how often each loop runs in a region)
do  -- (first: after an error a region is not entered for lack of a CallInfo)
  local A = {__index = {m = type}}
  local function meth(K, n) local s = 0 for i = 1, n do s = s + #setmetatable({x = i}, K):m() end return s end
  print(meth(A, 200)) print(meth(A, 200))
  A.__index = nil
  local a = setmetatable({}, A) collectgarbage()  -- (sets the bits of 'tr_mtok' in A)
  print((pcall(meth, A, 200)), a.m)
end
do
  local function adds(k) return function(a, b) return a.x + b.x + k end end
  local V, W = {__add = adds(0)}, {__bogus = adds(1000)}
  local function sum(a, b, n) local s = 0 for i = 1, n do s = s + (a + b) end return s end
  local v, w = setmetatable({x = 1}, V), setmetatable({x = 2}, W)
  print(sum(v, v, 200), sum(w, v, 200), sum(v, w, 200), pcall(sum, w, w, 9))
  local A = {__index = {m = function(o) return o.x end}}
  local B = {__index = setmetatable({q = function(o) return -1 end}, {__index = {m = function(o) return o.x * 3 end}})}
  local K = A
  local function meth(n) local s = 0 for i = 1, n do s = s + setmetatable({x = i}, K):m() end return s end
  print(meth(200)) K = B print(meth(200))
  -- the method goes: its node stays, without a value
  K = A setmetatable(A.__index, {__index = {m = function(o) return o.x * 5 end}})
  print(meth(200)) A.__index.m = nil print(meth(200))
end
-- the same where the metatable itself is not compared: two classes, or C functions
do
  local function adds(k) return function(a, b) return a.x + b.x + k end end
  local U, V, W = {__add = adds(0)}, {__add = adds(10)}, {__bogus = adds(1000)}
  local function sum(a, b, c, n) local s = 0 for i = 1, n do s = s + (a + c); a, b = b, a end return s end
  local u, v, w = setmetatable({x = 1}, U), setmetatable({x = 3}, V), setmetatable({x = 2}, W)
  for _ = 1, 3 do print(sum(u, v, v, 200)) end
  print(sum(w, w, v, 200), pcall(sum, w, w, w, 9))
  local function virt(M, N, c, n) local s = 0
    for i = 1, n do s = s + (setmetatable({x = i}, M) + c); M, N = N, M end return s end
  for _ = 1, 3 do print(virt(U, V, v, 200)) end
  print(virt(W, W, v, 200), pcall(virt, W, W, w, 9))
  local A = {__index = {m = type}}
  local B = {__index = setmetatable({q = rawlen}, {__index = {m = next}})}
  local C = {__index = function() return rawlen end}
  local R = {table = 1, x = 2, [0] = 3}
  local function meth(K, n) local s = 0 for i = 1, n do s = s + R[setmetatable({x = i}, K):m()] end return s end
  print(meth(A, 200)) print(meth(B, 200)) print(meth(A, 200)) print(meth(C, 200)) print(meth(A, 200))
  setmetatable(A.__index, {__index = {m = rawlen}}) A.__index.m = nil print(meth(A, 200))
end
-- a field that is nil is none: the class has it
do
  local C = {__index = {x = 7}}
  local function opt(t, n) local s = 0 for i = 1, n do s = s + setmetatable({x = t[i & 7]}, C).x end return s end
  print(opt({1, 2, 3, 4, 5, 6, 7, [0] = 0}, 200), opt({1, 2, 3, nil, 5, 6, 7, [0] = 0}, 200))
end
-- the table of the last turn is in use when the next one is made
local function last(n)
  local s, p = 0, {x = 0}
  for i = 1, n do
    local t = {x = i}
    s = s + p.x * 3 + t.x
    p = t
  end
  return s
end
print(last(300))
-- two names of one table; on some ways one of them gets another one
local function names(n)
  local s, o = 0, {x = 1000}
  for i = 1, n do
    local a = {x = i}
    local b = a
    if i % 3 == 0 then b = o end
    a.x = i + 7
    s = s + b.x
    if i % 5 == 0 then a = o end
    s = s + a.x + b.x
  end
  return s
end
print(names(300))
-- tables that are made late, again and again, are collected
local function late(n)
  local out, most, s = {}, 0, 0
  for i = 1, n do
    local t = {x = i, y = i}
    s = s + t.x + t.y + t.x + t.y
    if i % 4 == 0 then out[1] = t end
  end
  return collectgarbage("count"), out[1].x, s
end
collectgarbage()
local kb, x, s = late(200000)
print(kb < 3000, x, s)
-- numbers get a metatable: 2 * v is no longer the operator of v
do
  local M = {__mul = function(a, b) return a * b.x end}
  local v = setmetatable({x = 3}, M)
  local function mul(k, n)
    local s = 0
    for i = 1, n do s = s + 2 * v + k * v end
    return s
  end
  print(mul(1.5, 300), mul(1.5, 300))
  debug.setmetatable(0, {__mul = function() return 1000 end})
  print(mul(1.5, 300))
  debug.setmetatable(0, nil)
  print(mul(1.5, 300))
end
