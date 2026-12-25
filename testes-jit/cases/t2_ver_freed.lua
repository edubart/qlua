-- tier 2: a guard's link into a version that inlined a function freed since.
-- F's first version calls 'get', a C function, by a bridge; the version made
-- when 'x' was a float inlines 'small' and box.f, and so checks at its entry
-- what holds for all its calls.  'swap', called by the first version, frees the
-- function of box.f, puts another at (often) the address of its Proto, and
-- gives a float: the link must not lead to the old body.
local function mk (k)
  return load("return function (x) return x * 2 + " .. k .. " end")()
end
local function deep (n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local get = coroutine.wrap(function () while true do coroutine.yield(1) end end)
local function small (how) if how == 0 then return 1 end return 1.5 end
local box, nth = {}, 1
local function swap (how)
  if how == 0 then return 1 end
  box.f = nil
  collectgarbage(); collectgarbage()
  -- (no collection now: else none of the new functions gets the address)
  local keep = {}; collectgarbage("stop")
  for k = 1, nth do keep[k] = mk(1000) end
  box.f = keep[nth]
  deep(12)  -- (new CallInfos for the freed ones, which the entry asks for, too)
  collectgarbage("restart"); return 1.5
end
for t = 1, 24 do
  nth = t % 4 + 1
  local F = load[[
    return function (n, g, box, how)
      local z = 0
      for i = 1, n do
        local x = g(i % 5 == 0 and how or 0)
        z = box.f(x * 3)
      end
      return z
    end]]()
  box.f = mk(1)
  for r = 1, 3 do F(200, get, box, 0) end
  for r = 1, 2 do F(2000, small, box, 1) end
  print(t, F(5, swap, box, 1))           -- 1009.0
end
