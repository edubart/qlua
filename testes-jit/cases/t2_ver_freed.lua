-- tier 2: a guard's link into a version that inlined a function freed since.
-- F's first version calls 'big' (a bridge); the one made for floats inlines
-- 'small' and box.f, and so checks at its entry what holds for all its
-- calls.  'swap', called by the first version, frees the function of box.f,
-- puts another at (now and then) its address and gives a float: the link
-- must not lead to the old body.  (No collection while new functions are made:
-- else none of them gets the address.)
local function mk (k)
  return load("return function (x) return x * 2 + " .. k .. " end")()
end
local big = load("local x = ... " .. ("x = x * 3 % 1000 "):rep(60) .. "return 1")
local function small (i) if i == 11 then return 1.5 end return 1 end
local box, nth = {}, 1
local function swap (i, ...)
  if i ~= 5 then return 1 end
  box.f = nil
  collectgarbage(); collectgarbage()
  local keep = {}; collectgarbage("stop")
  for k = 1, nth do box.f = mk(1000); keep[k] = box.f end
  collectgarbage("restart"); return 1.5
end
for i = 1, 2000 do swap(1) end        -- (compiled: it returns into the region)
for t = 1, 60 do
  nth = t
  local F = load[[
    return function (n, g, box, ...)
      local z = 0
      for i = 1, n do
        local x = g(i)
        local y = x * 3 + x * 5 - x
        z = box.f(y)
      end
      return z
    end]]()
  box.f = mk(1)
  for r = 1, 200 do F(10, big, box) end
  for r = 1, 9000 do F(r % 4 == 0 and 12 or 10, small, box) end
  print(t, F(5, swap, box))           -- 1021.0
end
