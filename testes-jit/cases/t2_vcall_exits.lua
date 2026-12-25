-- Inlined functions of the value compiler (ljit_r_vcall.h): a loop before a return of
-- a known value that the caller tests (it never ended), exits at calls with open
-- arguments, and more arguments than a mask of slots has bits
do
  local function f (n)
    local r, s = false, 0
    for i = 1, n do s = s + i end
    return r
  end
  local function run (m, n)
    local d = 0
    for i = 1, m do if f(n) then d = d - 1 else d = d + 1 end end
    return d
  end
  print(run(80, 10))
end
do
  local x = 0.5
  local function f (n, r)
    local s = 0
    for i = 1, n do s = s + x; r = false end
    return r
  end
  local function run (m, n, r)
    local d = 0
    for i = 1, m do if f(n, r) then d = d - 1 else d = d + 1 end end
    return d
  end
  print(run(80, 10, true))
  print(run(80, 0, true), run(80, 1, true))
end
do
  local A = {} for i = 1, 50 do A[i] = i end
  local u = 0
  local function s3 (...)
    local a, b, c = ...; if c > 9 then u = u + 1 else u = u - 1 end
    local v = A[c]
    if not v then local t = {...} v = #t * 1000 + t[#t] + t[40] end
    return v + b
  end
  local function s1 (...) local _, x = ... return s3(7, 9, x, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, ...) end
  local function run (n) local s = 0 for i = 1, n do s = s + s1(1, (i * 7) % 50 + 1, 1000, 1001, 1002, 1003, 1004, 1005, 1006, 1007, 1008, 1009, 1010, 1011, 1012, 1013, 1014, 1015, 1016, 1017, 1018, 1019, 1020, 1021, 1022, 1023, 1024, 1025, 1026, 1027) end return s end
  for _ = 1, 3 do print(run(50)) end
  A[20] = false
  print(run(50))
  A[20] = 1.5
  print(run(50))
  print(u)
end
do
  local u = 0
  local function mk () return function (a, b, c) return a + c end end
  local function other (...) return select("#", ...) end
  local fs = {} for i = 1, 50 do fs[i] = mk() end
  local function w (x, ...) if x > 25 then u = u + 1 return ... else u = u + 2 return ... end end
  local function run (n) for i = 1, n do local r = fs[i](7, w(i, 8, 9)) if r ~= 16 then print(i, r) end end end
  for _ = 1, 200 do run(50) end
  fs[30] = other
  for k = 1, 15 do run(50) end
end
do
  local u = 0
  local fs = {} for i = 1, 50 do fs[i] = function (a, b, c) return a + c end end
  local function other (...) return select("#", ...), (select(3, ...)), (select(40, ...)) end
  local function w (x) if x > 25 then u = u + 1 return 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81 else u = u + 2 return 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181 end end
  local function run (n) for i = 1, n do local r, a, b = fs[i](2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, w(i)) if r ~= 6 then print(i, r, a, b) end end end
  for _ = 1, 200 do run(50) end
  fs[30] = other
  run(50)
end
