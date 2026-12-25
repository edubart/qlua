-- tier 2: a guard's link into a version that inlined a function freed since.
-- F's first version calls 'get', a C function, by a bridge; the version made
-- when 'x' was a float inlines 'small' and box[1], and so checks at its entry
-- what holds for all its calls.  'swap', called by the first version, frees the
-- function of box[1], puts another at the address of its Proto, and
-- gives a float: the link must not lead to the old body.
local function mk (k)
  return load("return function (x) return x * 2 + " .. k .. " end")
end
local function deep (n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local get = coroutine.wrap(function () while true do coroutine.yield(1) end end)
local function small (how) if how == 0 then return 1 end return 1.5 end
local box = {}  -- the function, and the chunk that made it
local function swap (how)
  if how == 0 then return 1 end
  box[1], box[2] = nil
  collectgarbage(); collectgarbage()
  -- (no collection now: else none of the new functions gets the address; the
  -- chunk died with its function, so that a new pair gets the two places)
  collectgarbage("stop"); box[1] = mk(1000)()
  deep(12)  -- (new CallInfos for the freed ones, which the entry asks for, too)
  collectgarbage("restart"); return 1.5
end
for t = 1, 8 do
  local F = load[[
    return function (n, g, box, how)
      local z = 0
      for i = 1, n do
        local x = g(i % 5 == 0 and how or 0)
        z = box[1](x * 3)
      end
      return z
    end]]()
  collectgarbage()
  box[2] = mk(1); box[1] = box[2]()
  for r = 1, 3 do F(200, get, box, 0) end
  for r = 1, 2 do F(2000, small, box, 1) end
  print(t, F(5, swap, box, 1))           -- 1009.0
end
