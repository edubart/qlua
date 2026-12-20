-- tier 2: OP_TEST decided statically on a slot typed at the head must be
-- guarded at entry (was: a later call with nil/false took the numeric path)
-- TEST on an unguarded numeric slot
local function f(x)
  local s = 0
  for i = 1, 10 do
    if x then s = s + i end
  end
  return s
end
print(f(1), f(nil), f(false), f(2.5), f(nil))
local function g(x)
  local s = 0
  for i = 1, 10 do
    if not x then s = s + i end
  end
  return s
end
print(g(1), g(nil), g(1), g(false))
