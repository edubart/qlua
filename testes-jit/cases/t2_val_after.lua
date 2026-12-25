-- The value compiler (ljit_r_val.h): the index of a counted loop is one register,
-- which the loop's end moves on; what had its value must keep it.
-- And operations without a use, #t behind a condition, the longest step.
local function prev (n)  -- the last index but one
  local last, prev = 0, 0
  for i = 1, n do prev = last; last = i end
  return prev, last
end
local function prevdown (n, x)  -- with a step, and a value for each register
  local a, b, c, d, e, s = 0, 0, 0, 0, 0, 0
  for i = n, 1, -3 do e = d; d = c; c = b; b = a; a = i; s = s + x + e end
  return a, b, c, d, e, s
end
local o, up = {n = 0}, 0
local function stored (t)  -- a field, an item and an upvalue that hold the index
  local s = 0
  for _ = 1, 2 do
    for i = 1, 10 do o.n = i end
    s = s + o.n
    for i = 1, 10, 3 do up = i + 1 end
    s = s * 100 + up + 5
    for i = 9, 2, -1 do t[3] = i end
    s = s * 100 + t[3]
  end
  return s
end
local function unused (s, n)
  local x = 0
  for i = 1, n do x = s & 3; x = i end
  return x
end
local function len (t, n)
  local s = 0
  for i = 1, n do if i > 50 then s = s + #t end end
  return s
end
local function far (t, a, b, x)
  local s = 0.0
  for i = a, b, -32768 do s = s + t[x - i] end
  return s
end
local w, big = {1, 2, 3, 4, 5, 6, 7, 8}, {}
for i = 1, 103000 do big[i] = 0.5 end
for i = 1, 60 do
  prev(10); prevdown(20, 1); stored(w); unused(1, 10); len(w, 60)
  far(big, 100000, 60000, 170000)
end
print(prev(10))
print(prevdown(20, 1))
print(stored(w))
print(pcall(unused, {}, 10))
print(pcall(unused, 2.5, 10))
print(pcall(unused, setmetatable({}, {__band = function () print("band") return 1 end}), 2))
do  -- (each # begins where the last one ended)
  local t = {1, 2, 3, 4, 5, 6, 7, 8}
  io.write(#t, " ")
  t[8] = nil
  len(t, 40)
  for _, i in ipairs{7, 6, 5, 4, 2} do t[i] = nil end
  print(#t)
end
big[102768] = 7  -- an integer among floats
print(far(big, 100000, 60000, 170000))
