local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- arrays that grow in regions of the value compiler ('VO_ROOM', ljit_r_val.h)
-- decide: deopts 0;
local function fill (n, v) local t = {}; for i = 1, n do t[i] = v end return t end
local function push (t, n) for i = 1, n do t[#t + 1] = i * 0.5 end return t end
local function small (n)
  local s = 0
  for i = 1, n do
    local r = {}
    for j = 1, 5 do r[j] = j + i end
    s = s + #r + r[5] + r[1]
  end
  return s
end
local function stack (t, n)
  local p = 0
  for i = 1, n do
    if i % 5 < 3 then p = p + 1; t[p] = i else t[p] = nil; p = p - 1 end
  end
  return p, #t
end
-- the array moves: another load of it, and one of an item, after that
local function moved (t, n)
  local s = 0
  for i = 2, n do s = s + t[1]; t[i] = i; t[1] = i; s = s + t[1] + t[i - 1] end
  return s
end
for turn = 1, 3 do
  local t = fill(100 * turn, turn)
  print(#t, t[1], t[100], t[100 * turn], t[100 * turn + 1])
  t = push(push({}, 70), turn); print(#t, t[1], t[70], t[71], next(t, #t))
  print(small(40 + turn)); print(stack({}, 300)); print(moved({1}, 200))
end
