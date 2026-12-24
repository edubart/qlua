-- tier 2: a region given up (point t2.ver.giveup) while activations of it wait in
-- bridges, under recursion, and in suspended coroutines
-- needs names
local function one (x) return x * 2 + 1 end
local function two (x) return x - 3 end
local function three (x) return x // 2, 7 end
local out = {}
local function log (...) out[#out + 1] = table.concat({...}, " ") end
local apply
local function bridge (k, d)          -- runs inside apply's frame
  if d > 0 then
    local s = 0
    for i = 1, 9000 do s = s + apply(i % 2 == 0 and two or three, i, 0) end
    return s + k
  end
  return k
end
function apply (f, x, d, h)
  local a, b = x * 2, x + 0.5
  local y = f(x)
  if h then y = y + h(x, d) end
  local z = f(a)
  return y + z + b
end
local function call (...) return (apply(...)) end
local s = 0
for i = 1, 3000 do s = s + call(one, i, 0) end
print(s)
for i = 1, 1400 do s = s + call(i % 2 == 0 and one or two, i, 0) end
print(s)
-- outer frames of 'apply' wait in the bridge while it is given up
local function deep (n) 
  return apply(one, n, 1, function (x, d)
    if n == 0 then return bridge(x, 1) end
    return deep(n - 1) end)
end
print(deep(20)); print(deep(3))
-- coroutines suspended inside
local cos = {}
for i = 1, 50 do
  cos[i] = coroutine.wrap(function ()
    local r = 0
    for j = 1, 40 do
      r = r + apply(j % 3 == 0 and two or one, i * j, 0, function (x)
        local g = coroutine.yield(x); return g end)
    end
    return "end " .. r
  end)
end
for i = 1, 50 do cos[i]() end
for i = 1, 9000 do s = s + call(i % 2 == 0 and two or three, i, 0) end
collectgarbage()
for r = 1, 40 do for i = 1, 50 do local v = cos[i](r * 0.5 + i); if r == 40 then print(v) end end end
print(s)
