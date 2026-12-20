-- M10: tier-1 loop heads are padded with a NOP to a 16-byte boundary;
-- execution falls through the padding on loop entry.  Loop heads at pc 0
-- (right after the prologue, which fast self-calls skip), after a
-- stripped tail jump, after a compare, nested, and goto/repeat loops.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

-- loop head at pc 0: a backward goto to the first instruction
local function g0 (n)
  ::top::
  n = n - 1
  if n > 0 then goto top end
  return n
end

-- self-recursive with a loop at pc 0 (CALL__self skips the prologue)
local function rec (n, acc)
  ::again::
  acc = acc + n
  n = n - 1
  if n % 3 ~= 0 and n > 0 then goto again end
  if n <= 0 then return acc end
  return rec(n, acc)
end

case("loop.head_pc0", function (i)
  return g0(i % 7 + 1), rec(i % 11 + 1, 0)
end)

case("loop.nested", function (i)
  local s = 0
  for a = 1, i % 5 do
    for b = a, 4 do
      local k = 0
      while k < b do k = k + 1; s = s + k end
      repeat s = s - 1 until s % 2 == 0
    end
  end
  return s
end)

case("loop.float_and_empty", function (i)
  local s = 0.0
  for x = 0.5, i % 4, 0.5 do s = s + x end
  for _ = 1, 0 do s = s + 1 end
  local t = {}
  for k = 1, i % 6 do t[k] = k * 2 end
  for _, v in ipairs(t) do s = s + v end
  return s
end)
