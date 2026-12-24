-- What a loop keeps ('fixed' in ljit_r_tr.c) in inlined functions that change
-- the variable their argument comes from, over jumps back to the loop, and of
-- fields that are found through an '__index' that changes.
do  -- the object of an '__index' function, whose variable that function changes
  local A, B, V = {n = 3}, {n = 10}, {}
  local cur, s = setmetatable(A, V), 0
  setmetatable(B, V)
  V.__index = function (o, k)
    if cur == A then cur = B else cur = A end
    return o.n
  end
  V.__add = function (o, x)
    if cur == A then cur = B else cur = A end
    return o.n + x
  end
  for r = 1, 200 do
    for i = 1, r % 7 + 20 do s = (s * 3 + cur.x) % 1009 end
    for i = 1, r % 7 + 20 do s = (s * 3 + (cur + 1)) % 1009 end
    if r % 20 == 0 then print(s) end
  end
end
do
  local A, B = {n = 3, r = {1, 2, 3}}, {n = 10, r = {5, 6, 7}}
  local function f(n)
    local cur, s = A, 0
    local function h(o) if cur == A then cur = B else cur = A end return o.n end
    local function h2(o) cur = (cur == A) and B or A; return o.n + o.r[2] end
    for i = 1, n do s = (s * 3 + h(cur)) % 1009 end
    for i = 1, n do s = (s * 3 + h2(cur)) % 1009 end
    for i = 1, n do s = (s * 3 + cur.n) % 1009; h(cur) end
    return s
  end
  local function g(n)
    local cur, s, oth = A, 0, B
    local function sw() local t = cur; cur = oth; oth = t end
    for i = 1, n do s = (s * 3 + cur.n) % 1009; sw() end
    for i = 1, n do sw(); s = (s * 3 + cur.r[1]) % 1009 end
    local k = 1
    local function inc() k = k % 3 + 1 end
    for i = 1, n do inc(); s = (s * 3 + A.r[k]) % 1009 end
    return s
  end
  for i = 1, 100 do print(f(i), g(i)) end
  local cur, s, oth = A, 0, B
  local function sw() local t = cur; cur = oth; oth = t end
  local function h(o) sw(); return o.n end
  for i = 1, 300 do s = (s * 3 + cur.n) % 1009; sw() end
  for i = 1, 301 do s = (s * 3 + h(cur)) % 1009 end
  print(s)
end
do
  local function f(o, n)
    local s, k, j, x = 0, 0, 0, 1
    goto start
    ::next::
    o.n = k * 7
    ::start::
    repeat
      s = s + x
      if s % 5 > 3 then s = s - x end
      x = o.n
      s = s + x
      j = j + 1
    until j % 6 == 0
    k = k + 1
    if k < n then goto next end
    o.n = 1
    return s, x
  end
  for r = 1, 60 do print(f({n = r}, 9)) end
end
do  -- a field found through '__index', which every turn changes
  local A, B = {rows = {{}, {1.5, 1.5}}, w = 3}, {rows = {{}, {100.5, 100.5}}, w = 5}
  local function f (o, M, n)
    local s, a, b = 0, A, B
    for i = 1, n do s = s % 1000 + o.rows[2][i % 2 + 1]; M.__index = a; a, b = b, a end
    return s
  end
  local function g (o, M, n)
    local s, a, b = 0, A, B
    for i = 1, n do s = (s * 2 + o.w) % 1001; M.__index = a; a, b = b, a end
    return s
  end
  for k = 1, 60 do
    local M = {__index = A}
    print(f(setmetatable({}, M), M, k))
    print(g(setmetatable({}, M), M, k))
  end
end
