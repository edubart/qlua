local function bottomUp(depth)
  if depth > 0 then
    return { left = bottomUp(depth - 1), right = bottomUp(depth - 1) }
  end
  return { left = nil, right = nil }
end

local function check(node)
  if node.left == nil then return 1 end
  return 1 + check(node.left) + check(node.right)
end

local n = tonumber(arg[1])
local minDepth = 4
local maxDepth = math.max(minDepth + 2, n)
do
  local stretch = bottomUp(maxDepth + 1)
  print(string.format("stretch tree of depth %d\t check: %d", maxDepth + 1, check(stretch)))
end
local longLived = bottomUp(maxDepth)
for depth = minDepth, maxDepth, 2 do
  local iterations = 1
  for _ = 1, maxDepth - depth + minDepth do iterations = iterations * 2 end
  local sum = 0
  for _ = 1, iterations do sum = sum + check(bottomUp(depth)) end
  print(string.format("%d\t trees of depth %d\t check: %d", iterations, depth, sum))
end
print(string.format("long lived tree of depth %d\t check: %d", maxDepth, check(longLived)))
