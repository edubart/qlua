--@ other small=9
-- Binary trees (Computer Language Benchmarks Game style).
-- Stresses: small table allocation, recursion, garbage collector pressure.

local function bottom_up_tree(depth)
  if depth > 0 then
    depth = depth - 1
    local left = bottom_up_tree(depth)
    local right = bottom_up_tree(depth)
    return { left, right }
  else
    return {}
  end
end

local function item_check(tree)
  local left = tree[1]
  if left then
    return 1 + item_check(left) + item_check(tree[2])
  else
    return 1
  end
end

local N = tonumber(arg and arg[1]) or 16
local min_depth = 4
local max_depth = N
if min_depth + 2 > N then
  max_depth = min_depth + 2
end

-- Every check count is folded into one checksum so all work is observable.
local checksum = 0

do
  local stretch_depth = max_depth + 1
  local stretch_tree = bottom_up_tree(stretch_depth)
  checksum = checksum + item_check(stretch_tree)
end

local long_lived_tree = bottom_up_tree(max_depth)

for depth = min_depth, max_depth, 2 do
  local iterations = 2 ^ (max_depth - depth + min_depth)
  local check = 0
  for _ = 1, iterations do
    check = check + item_check(bottom_up_tree(depth))
  end
  -- weight each depth so swapping work between depths changes the result
  checksum = checksum + check * depth
end

local long_check = item_check(long_lived_tree)
checksum = checksum + long_check

print(string.format("binarytrees %d %d", long_check, checksum))
