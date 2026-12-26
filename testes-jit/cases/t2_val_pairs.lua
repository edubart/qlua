-- loops over 'pairs' and 'next' in the value compiler (vnextturn, ljit_v_loop.c).
-- Tables with one string key, or keys whose order does not depend on a hash seed
local function sum (t)
  local n, s = 0, 0
  for k, v in pairs(t) do n = n + 1; s = s + v end
  return n, s
end
local function keys (t)
  local s = 0
  for k in pairs(t) do s = s * 3 + k end
  return s
end
local function hash (n) local t = {} for i = 1, n do t[i + 0.5] = i end return t end
local function list (n) local t = {} for i = 1, n do t[i] = i end return t end
local h, a, holes = hash(20), list(20), list(20)
for i = 2, 18, 4 do holes[i] = nil; h[i + 0.5] = nil end
for _ = 1, 4 do print(sum(h)); print(sum(a)); print(sum(holes)); print(keys(h), keys(a)) end
-- nothing, both parts, other types, a metatable
print(sum({})); print(sum({x = 1, 5, 6})); print(sum({x = 1.5})); print(pcall(sum, {x = "a"}))
print(sum(setmetatable({x = 1}, {__index = {y = 2}})))
print(sum(setmetatable({x = 1}, {__pairs = function () return next, {5, 6} end})))
print(pcall(sum, 1), pcall(sum, nil))
-- a loop compiled for tables without array part gets one that has it; and the other
-- way; also where the region begins in the middle of the loop
local function turns (t, n)
  local s = 0
  for i = 1, n do for k, v in pairs(t[i]) do s = s * 2 % 1000003 + v end end
  return s
end
do
  local both, both2 = {5, 6, 7}, {5, 6, 7}
  both.x = 9; both2.x = 9
  local T = {} for i = 1, 60 do T[i] = hash(4) end T[55] = both
  print(turns(T, 60), turns(T, 60))
  T = {} for i = 1, 60 do T[i] = list(4) end T[55] = both2
  local function turns2 (t, n)
    local s = 0
    for i = 1, n do for k, v in pairs(t[i]) do s = s * 2 % 1000003 + v end end
    return s
  end
  print(turns2(T, 60), turns2(T, 60))
end
-- one long loop, whose region is entered in the middle: from the key that is there
for _, x in ipairs{list(9), hash(9), {[1.5] = 1, 2, 3, 4, 5, 6, 7, 8, 9}} do
  local function long (t) local s = 0 for k, v in next, t do s = (s * 3 + v) % 1000003 end return s end
  print(long(hash(300)), long(x), long(x), long(hash(200)))
  local function long (t) local s = 0 for k, v in next, t do s = (s * 3 + v) % 1000003 end return s end
  print(long(list(300)), long(x), long(x), long(list(200)))
end
-- all types of keys and values
local function types (t)
  local n = 0
  for i = 1, 3 do
    for k, v in pairs(t) do
      if k then n = n + 1 end
      if v then n = n * 2 end
      if k == v then n = n + 5 end
    end
  end
  return n
end
local f, o = function () end, {}
for _, t in ipairs{{[true] = false}, {[f] = f}, {[print] = 1}, {[o] = o}, {x = true}, {["x"] = "x"},
                   {[io.stdout] = io.stdout}, {[1.5] = 1.5}, {[-1] = -1}, {true, false, true}, {"a", "b"}, {o, o}} do
  print(types(t), types(t))
end
-- nested ones, breaks, fields of the table that change, the last key and value
local function nested (t)
  local a, b, k1, v1 = 0, 0
  for k, v in pairs(t) do
    for k2, v2 in pairs(t) do
      if k2 == k then a = a + v2; if v > 15 then break end end
      b = b + v2
    end
    k1, v1 = k, v
  end
  return a, b, k1, v1
end
for _ = 1, 3 do print(nested(h)); print(nested(holes)) end
-- the only entry of a table is found before the outer loops, and that there is no other
local function single (t, o)
  local last = 0
  for k, v in pairs(t) do
    last = v
    for k1, v1 in pairs(o) do for k2, v2 in next, t do last = k2 end end
  end
  return last
end
for _ = 1, 5 do print(single({true, false, true}, {x = 0.5})) end
local function fields (t)
  local s = 0
  for i = 1, 30 do for k, v in pairs(t) do t.x = v + i; s = s + v + t.x end end
  return s, t.x
end
for _ = 1, 3 do print(fields({x = 1})) end
local function inlined (n) local s = 0 for i = 1, n do local c, d = sum(h); s = s + c * d end return s end
for _ = 1, 3 do print(inlined(20)) end
do  -- (the loop around it is run too seldom for a region of its own, but at threshold 0)
  local T = {{}, list(9), {}, {[1000] = 1, 2, 3, 4, 5, 6, 7}}
  for i = 1, 3000 do T[1][i * 1000] = i; T[3][-i] = i end
  for i = 1, 4 do
    local s = 0
    for k, v in next, T[i] do s = (s * 3 + v) % 1000003 end
    print(s)
  end
end
-- the key 0 in the hash part, after an array part: not from the start again
do
  local function keys (t)
    local r = {}
    for k, v in pairs(t) do r[#r + 1] = k + v; if #r > 99 then break end end
    return #r
  end
  local a, b = {}, {[0] = 0, [70] = 1}
  for i = 1, 20 do a[i] = i; b[i] = i end
  for _ = 1, 5 do print("key 0", keys(a), keys(b)) end
end
