-- The value compiler, four programs found by review: a table made in the region gets
-- its metatable on one way only; variables of an inlined function in slots from 64 on;
-- the first item of a loop over ipairs, loaded before it is known to be there
do
  local M = {}; M.__index = {y = 5}
  local g = {z = {}}
  local function f(c)
    local t = {x = 1}
    g.z = t
    if c then setmetatable(t, M) end
    return t.y
  end
  local a, b = 0, 0
  for i = 1, 300 do
    local r = f(i % 3 == 0)
    if r == 5 then a = a + 1 elseif r == nil then b = b + 1 else print("odd", r) end
  end
  print(a, b)
end
do
  local M = {}; M.__index = {y = 5}
  local g = {z = {}}
  local function f(n)
    local t = {x = 1}
    g.z = t
    local s = ""
    local k = 0
    for i = 1, n do
      if t.y then k = k + 1 end
      if i == 3 then setmetatable(t, M) end
    end
    return k
  end
  local a = 0
  for i = 1, 300 do a = a + f(6) end
  print(a)
end
;(function ()
  -- slots from 64 on: the value of an inlined function's variable is read again from its
  -- slot after another one was stored there
  local refused = table.unpack
  local function g(a)
    local p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11, p12, p13, p14, p15, p16, p17, p18, p19, p20, p21, p22, p23, p24
    local a1, a2, a3, a4, a5, a6, a7, a8, a9 = a, a+1, a+2, a+3, a+4, a+5, a+6, a+7, a+8
    local w = refused({3})
    a1, a2, a3, a4, a5, a6, a7, a8, a9 = a2, a3, a4, a5, a6, a7, a8, a9, a1
    refused({3})
    return a1 .. a2 .. a3 .. a4 .. a5 .. a6 .. a7 .. a8, a9
  end
  local function f(n)
    local q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14, q15, q16, q17, q18, q19, q20, q21, q22, q23, q24, q25, q26, q27, q28, q29, q30, q31, q32, q33, q34, q35, q36
    local x, y
    for i = 1, n do x, y = g(1) end
    return x, y
  end
  for i = 1, 40 do local x, y = f(5) if x ~= "23456789" or y ~= 1 then print(i, x, y) return end end
  print("ok")
end)()
do
  local function f(a, n, l)
    local s = 0
    for i = 1, n do
      local z = i
      for _, u in ipairs(a) do s = s + u.x + z z = l end
    end
    return s
  end
  for r = 1, 5 do print(f({{x=1}, {x=2}}, 12, 0.5)) print(f({}, 5, 1.5)) end
end

-- an item that was a table when it was looked at, read again after a string was
-- stored there: the string keeps its type
do
  local function f(A, n, D)
    for i = n, 1, -1 do
      if i == 7 then
        for j = 5, 2, -1 do A[i + 1] = 's'; D[i] = A[i + 1] end
      end
    end
  end
  local A = {}
  for i = 1, 40 do A[i] = {} end
  for turn = 1, 7 do
    local D = {}
    f(A, 13, D); print(type(A[8]), D[7])
    if turn % 3 == 0 then A[8] = {} end
  end
end

-- a variable that is a table or nil when a loop begins, and a number or nil after
-- a turn
do
  local function f(n, t, k)
    local v, s, i = nil, 0, 0
    if n > k then v = t end
    while i < n do
      i = i + 1
      if v then s = s * 3 % 1000 + i end
      if i % 3 == 0 then v = nil else v = i + 0.5 end
    end
    return s, v
  end
  local r, t = {}, {}
  for i = 1, 60 do r[i] = f(i % 7 + 3, t, i % 5) end
  print(table.concat(r, " ")); print(f(20, t, 3)); print(f(20, t, 30))
end
