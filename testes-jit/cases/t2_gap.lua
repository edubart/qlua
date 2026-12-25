-- Regions in the middle of a function: the passes step from a region's last
-- instruction to the code inlined into it, over the rest of the function.
local function add(a, b) return a + b end
local function pick(t, i) if t[i] then return t[i] end return 0 end

local function f(t, n)
  local s, x = 0, 1.5
  for i = 1, n do s = s + i % 3 end                   -- nothing inlined
  if s < 0 then s = add(s, x); return s, x end        -- (never runs)
  for i = 1, n do s = add(s, pick(t, i)) end          -- two inlined
  for i = 1, n do
    for j = 1, 3 do x = add(x, t[j]) * 0.5 end
    s = s + pick(t, i)
  end
  local k = 0
  goto start                                          -- a loop entered behind
  ::top::                                             -- its head
  if k > n then goto out end
  s = s + 1
  ::start::
  k = k + 1
  if k % 4 ~= 0 then goto top end
  s = add(s, k)
  goto top
  ::out::
  while true do                                       -- to the function's end
    s = s - 1
    if s % 7 == 0 then return s, x end
  end
end

local t = {}
for i = 1, 40 do t[i] = i end
for i = 1, 60 do
  local s, x = f(t, 40 + i % 3)
  if i % 20 == 0 then print(i, s, x) end
end
t[2] = 2.5                                            -- other types: versions
for i = 1, 60 do
  local s, x = f(t, 40)
  if i % 20 == 0 then print(i, s, x) end
end
