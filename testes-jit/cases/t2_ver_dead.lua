-- tier 2: a guard's link leads into a version that inlined a function freed
-- since, whose address another function got (as t2_ver_freed.lua, but it
-- happens each time).  Each way in must look whether the inlined functions
-- are alive: the version's second entry (point t2.room.link), and its head,
-- when the check that fails is there (point t2.room.head).
-- Many activations wait inside of the region, in coroutines; then the
-- function dies, as many others are made, and each activation goes on with
-- another one of them.
-- decide: deopts 830;
local mid = [[
return function (n, g, box)
  local z = 0
  for i = 1, n do
    local x = g(i)
    local y = x * 3 + x * 5 - x
    z = box.f(y)
  end
  return z
end]]
local head = [[  -- (a chunk: its only region is the loop)
  local n, g, box = ...
  local z, x, i = 0, 1, 1
  repeat
    local y = x * 3 + x * 5 - x
    z = box.f(y)
    i = i + 1
    x = g(i)
  until i > n
  return z]]
local function mk (k)
  return load("return function (x) return x * 2 + " .. k .. " end")()
end
local function big (...t) return t.n end  -- (such functions are not inlined)
local function small (i) if i == 6 then return 1.5 end return 1 end
local function wait (i, ...t)
  if i ~= 4 then return 1 + t.n end
  coroutine.yield()
  return 1.5
end
local M = 200
for _, src in ipairs{mid, head} do
  local wrong = 0
  for r = 1, 3 do
    local F, box, co, keep = load(src), {f = mk(1)}, {}, {}
    if src == mid then F = F() end
    for k = 1, 80 do F(5, big, box) end
    for k = 1, 160 do F(k % 2 == 0 and 7 or 5, small, box) end
    for k = 1, M do
      co[k] = coroutine.wrap(function () return F(4, wait, box) end)
      co[k]()
    end
    box.f = nil
    collectgarbage(); collectgarbage()
    for k = 1, M do keep[k] = mk(1000) end
    for k = 1, M do
      box.f = keep[k]
      if co[k]() ~= 1021.0 then wrong = wrong + 1 end
    end
  end
  print(wrong)
end
